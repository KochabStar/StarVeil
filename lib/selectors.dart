import 'dart:convert';

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html;
import 'package:xml/xml.dart';
import 'package:xml/xpath.dart';

/// 只解析字段、数组下标与通配符；不解释脚本、过滤表达式或函数。
class JsonPath {
  JsonPath(String path) {
    if (!path.startsWith(r'$')) {
      throw const FormatException('JSONPath 需要以 \$ 开始');
    }
    var index = 1;
    while (index < path.length) {
      final m = _token.matchAsPrefix(path, index);
      if (m == null || parts.length >= 32) {
        throw FormatException('不支持的 JSONPath：$path');
      }
      parts.add(
        m[1] ?? m[2] ?? m[3] ?? (m[4] == '*' ? null : int.parse(m[4]!)),
      );
      index = m.end;
    }
  }
  static final _token = RegExp(
    r'''\.([\w-]+)|\["([^"\\]+)"\]|\['([^'\\]+)'\]|\[(\d+|\*)\]''',
  );
  final parts = <Object?>[];
  List<Object> select(Object? root) {
    var values = <Object>[?root];
    for (final p in parts) {
      final next = <Object>[];
      for (final v in values) {
        if (p == null && v is List) {
          next.addAll(v.whereType<Object>());
        }
        if (p is int && v is List && p < v.length && v[p] != null) {
          next.add(v[p]);
        }
        if (p is String && v is Map && v[p] != null) next.add(v[p]);
        if (next.length > 4096) throw const FormatException('规则匹配结果过多');
      }
      values = next;
    }
    return values;
  }
}

final _validXmlName = RegExp(r'^[A-Za-z_][A-Za-z0-9_.-]*$');

// 先按 HTML5 解析不完整的网页，再构造供 XPath 查询的节点树；自动跳过 Vue/HTMX 等非法 XML 属性名。
XmlElement _xml(dom.Element node) {
  final rawTag = node.localName ?? 'div';
  final tag = _validXmlName.hasMatch(rawTag) ? rawTag : 'div';
  final attrs = <XmlAttribute>[];
  final seen = <String>{};
  for (final a in node.attributes.entries) {
    final key = a.key;
    if (key is! String || !_validXmlName.hasMatch(key) || !seen.add(key)) {
      continue;
    }
    attrs.add(XmlAttribute(XmlName(key), a.value));
  }
  return XmlElement(
    XmlName(tag),
    attrs,
    [
      for (final child in node.nodes)
        if (child is dom.Element)
          _xml(child)
        else if (child is dom.Text)
          XmlText(child.data),
    ],
  );
}

class DocumentQuery {
  DocumentQuery(this.mode, String body) {
    if (mode == 'api') {
      final value = jsonDecode(body);
      if (value == null) throw const FormatException('空 JSON 响应');
      root = value;
    } else {
      final doc = html.parse(body);
      root = mode == 'css' ? doc : XmlDocument([_xml(doc.documentElement!)]);
    }
  }
  final String mode;
  late final Object root;
  final _paths = <String, JsonPath>{};

  List<Object> select(Object node, String path) {
    if (path == '.' || path.isEmpty) return [node];
    if (mode == 'api') return (_paths[path] ??= JsonPath(path)).select(node);
    if (mode == 'css') {
      if (node is dom.Document) return node.querySelectorAll(path);
      return (node as dom.Element).querySelectorAll(path);
    }
    // Kazumi 的条目内 // 查询相对于当前条目，不能跳回整页。
    var xpath = path;
    if (node is! XmlDocument && path.startsWith('/')) xpath = '.$path';
    xpath = xpath.replaceAllMapped(
      RegExp(r'''@([\w-]+)\s*\*=\s*('[^']*'|"[^"]*")'''),
      (m) => 'contains(@${m[1]},${m[2]})',
    );
    if (xpath.length > 512 ||
        RegExp(r'[^\w-](?:for|let)\s+\$|[{};]|::|\$').hasMatch(xpath)) {
      throw const FormatException('仅支持 XPath 节点查询');
    }
    for (final fn in RegExp(r'([\w:-]+)\s*\(').allMatches(xpath)) {
      if (!const {
        'contains',
        'starts-with',
        'ends-with',
        'text',
        'normalize-space',
        'position',
        'last',
        'not',
        'concat',
      }.contains(fn[1])) {
        throw const FormatException('不支持此 XPath 函数');
      }
    }
    return (node as XmlNode).xpath(xpath).take(4097).toList();
  }

  String field(Object node, String path, {String? attribute}) {
    final value = select(node, path).firstOrNull;
    if (value == null) return '';
    if (value is dom.Element) {
      return (attribute == null
              ? value.text
              : value.attributes[attribute] ?? '')
          .trim();
    }
    if (value is XmlElement) {
      return (attribute == null
              ? value.innerText
              : value.getAttribute(attribute) ?? '')
          .trim();
    }
    if (value is XmlNode) return value.value?.trim() ?? '';
    if (value is String || value is num) return value.toString().trim();
    return '';
  }
}
