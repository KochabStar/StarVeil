import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:xml/xml.dart';

import 'catalog.dart';

enum CommentMode { scroll, top, bottom }

class TimedComment {
  const TimedComment(this.ms, this.text, this.mode, this.rgb, {this.mergedText});
  final String? mergedText;
  final int ms, rgb;
  final String text;
  final CommentMode mode;

  static TimedComment? parse(Object? row) {
    int? ms, color;
    Object? mode, text;
    if (row is List && row.length >= 2 && row[0] is int) {
      ms = row[0];
      text = row[1];
      if (row.length > 2) mode = row[2];
      if (row.length > 3) color = int.tryParse('${row[3]}');
    } else if (row is Json && row['p'] is String) {
      final p = (row['p'] as String).split(',');
      if (p.length < 3) return null;
      final seconds = double.tryParse(p[0]);
      if (seconds == null ||
          !seconds.isFinite ||
          seconds < 0 ||
          seconds > 864000) {
        return null;
      }
      ms = (seconds * 1000).round();
      mode = p[1];
      color = int.tryParse(p[2]);
      text = row['m'];
    }
    if (ms == null || ms < 0 || text is! String) return null;
    final body = text.replaceAll(RegExp(r'[\r\n]+'), ' ').trim();
    if (body.isEmpty || body.length > 300) return null;
    final kind = switch ('$mode') {
      'top' || '5' => CommentMode.top,
      'bottom' || '4' => CommentMode.bottom,
      'scroll' || 'null' || '1' || '2' || '3' => CommentMode.scroll,
      _ => null,
    };
    if (kind == null) return null;
    return TimedComment(
      ms,
      body,
      kind,
      color != null && color >= 0 && color <= 0xffffff ? color : 0xffffff,
    );
  }
}

List<TimedComment> parseComments(Object? rows) {
  if (rows is! List) throw const FormatException('缺少弹幕列表');
  if (rows.length > 50000) throw const FormatException('单集弹幕超过 50000 条');
  final valid = rows.map(TimedComment.parse).whereType<TimedComment>().toList();
  if (rows.isNotEmpty && valid.isEmpty) throw const FormatException('未找到有效弹幕');
  valid.sort((a, b) => a.ms.compareTo(b.ms));
  return valid;
}

List<TimedComment> parseCommentFile(String raw) {
  final content = raw.trimLeft();
  if (content.startsWith('<')) {
    if (content.contains('<!DOCTYPE')) throw const FormatException('不支持 DTD');
    final doc = XmlDocument.parse(content);
    return parseComments([
      for (final d in doc.findAllElements('d'))
        if ((d.getAttribute('p') ?? '').split(',') case [
          final time,
          final mode,
          _,
          final color,
          ...,
        ])
          {'p': '$time,$mode,$color', 'm': d.innerText},
    ]);
  }
  final json = jsonDecode(content);
  return parseComments(json is Json ? json['comments'] : json);
}

class CommentStyle {
  static const areas = [0.25, 0.5, 0.75, 1.0];
  CommentStyle({
    this.enabled = true,
    this.opacity = .9,
    this.speed = 1,
    this.rows = 6,
    this.blocked = '',
    this.modes = const {...CommentMode.values},
    this.mergeDuplicates = false,
    this.simplifyChinese = false,
    this.area = 1.0,
    this.protectSubtitle = false,
    this.showHeatmap = true,
  });
  bool enabled;
  double opacity, speed;
  int rows;
  String blocked;
  Set<CommentMode> modes;
  bool mergeDuplicates;
  bool simplifyChinese;
  double area;
  bool protectSubtitle, showHeatmap;
  Json get data => {
    'enabled': enabled,
    'opacity': opacity,
    'speed': speed,
    'rows': rows,
    'blocked': blocked,
    'modes': modes.map((e) => e.name).toList(),
    'mergeDuplicates': mergeDuplicates,
    'simplifyChinese': simplifyChinese,
    if (area != 1) 'area': area,
    if (protectSubtitle) 'protectSubtitle': true,
    if (!showHeatmap) 'showHeatmap': false,
  };
  factory CommentStyle.fromJson(Json v) => CommentStyle(
    enabled: v['enabled'] ?? true,
    opacity: ((v['opacity'] as num?) ?? .9).clamp(.2, 1).toDouble(),
    speed: ((v['speed'] as num?) ?? 1).clamp(.5, 2).toDouble(),
    rows: ((v['rows'] as int?) ?? 6).clamp(1, 12),
    blocked: v['blocked'] ?? '',
    modes: CommentMode.values
        .where(
          (m) => v['modes'] == null || (v['modes'] as List).contains(m.name),
        )
        .toSet(),
    mergeDuplicates: v['mergeDuplicates'] == true,
    simplifyChinese: v['simplifyChinese'] == true,
    area: switch (v['area']) {
      num a when a >= .25 && a <= 1 => a.toDouble(),
      _ => 1,
    },
    protectSubtitle: v['protectSubtitle'] == true,
    showHeatmap: v['showHeatmap'] != false,
  );

  bool block(TimedComment comment) {
    final text = comment.mergedText ?? comment.text;
    // 避免弹幕中的分隔符、斜杠被当作多条规则或任意正则。
    final literal = RegExp.escape(text)
        .replaceAll(',', r'\x2c')
        .replaceAll('，', r'\uff0c');
    final rule = text.contains(RegExp('[,，]')) || text.startsWith('/')
        ? '/^$literal\$/'
        : text;
    final updated = blocked.isEmpty ? rule : '$blocked\n$rule';
    if (updated.length > 512) return false;
    blocked = updated;
    return true;
  }

  List<TimedComment> filter(Iterable<TimedComment> comments) {
    final rawRules = blocked
        .split(RegExp('[,，\n]'))
        .map((w) => w.trim())
        .where((w) => w.isNotEmpty);
    final words = <String>{};
    final patterns = <RegExp>[];
    for (final rule in rawRules) {
      if (rule.length > 2 && rule.startsWith('/') && rule.endsWith('/')) {
        try {
          patterns.add(
            RegExp(rule.substring(1, rule.length - 1), caseSensitive: false),
          );
        } on FormatException {
          // 忽略无效正则，避免阻断其余弹幕过滤。
        }
      } else {
        words.add(rule.toLowerCase());
      }
    }
    final filtered = <TimedComment>[];
    for (final c in comments) {
      if (!modes.contains(c.mode)) continue;
      final text = simplifyChinese ? simplifyTraditional(c.text) : c.text;
      final lower = text.toLowerCase();
      if (words.any(lower.contains)) continue;
      if (patterns.any((re) => re.hasMatch(text))) continue;
      filtered.add(
        identical(text, c.text) ? c : TimedComment(c.ms, text, c.mode, c.rgb),
      );
    }
    if (!mergeDuplicates || filtered.length < 2) return filtered;
    const windowMs = 6000;
    final out = <TimedComment>[];
    final counts = <int>[];
    final recentByKey = <String, int>{};
    for (final c in filtered) {
      final key = '${c.mode.index}:${c.text.trim().toLowerCase()}';
      final prevIndex = recentByKey[key];
      if (prevIndex != null && c.ms - out[prevIndex].ms <= windowMs) {
        counts[prevIndex]++;
      } else {
        recentByKey[key] = out.length;
        out.add(c);
        counts.add(1);
      }
    }
    for (var i = 0; i < out.length; i++) {
      if (counts[i] > 1) {
        final c = out[i];
        out[i] = TimedComment(
          c.ms,
          '${c.text} ×${counts[i]}',
          c.mode,
          c.rgb,
          mergedText: c.text,
        );
      }
    }
    return out;
  }
}

const _tradToSimp = <String, String>{
  '萬': '万', '與': '与', '專': '专', '業': '业', '叢': '丛', '東': '东', '絲': '丝', '丟': '丢',
  '兩': '两', '嚴': '严', '喪': '丧', '個': '个', '豐': '丰', '臨': '临', '為': '为', '麗': '丽',
  '舉': '举', '麼': '么', '義': '义', '烏': '乌', '樂': '乐', '喬': '乔', '習': '习', '鄉': '乡',
  '書': '书', '買': '买', '亂': '乱', '爭': '争', '於': '于', '虧': '亏', '雲': '云', '亞': '亚',
  '產': '产', '親': '亲', '億': '亿', '僅': '仅', '從': '从', '侖': '仑', '倉': '仓', '儀': '仪',
  '們': '们', '價': '价', '眾': '众', '優': '优', '會': '会', '傳': '传', '傷': '伤', '倫': '伦',
  '偽': '伪', '體': '体', '餘': '余', '傭': '佣', '偵': '侦', '側': '侧', '僑': '侨', '倆': '俩',
  '儉': '俭', '債': '债', '傾': '倾', '償': '偿', '儲': '储', '兒': '儿', '兌': '兑', '黨': '党',
  '蘭': '兰', '關': '关', '興': '兴', '茲': '兹', '養': '养', '獸': '兽', '內': '内', '岡': '冈',
  '冊': '册', '寫': '写', '軍': '军', '農': '农', '馮': '冯', '沖': '冲', '決': '决', '況': '况',
  '凍': '冻', '淨': '净', '涼': '凉', '減': '减', '湊': '凑', '幾': '几', '鳳': '凤', '凱': '凯',
  '擊': '击', '鑿': '凿', '劃': '划', '劉': '刘', '則': '则', '剛': '刚', '創': '创', '刪': '删',
  '別': '别', '劑': '剂', '劍': '剑', '劇': '剧', '勸': '劝', '辦': '办', '務': '务', '動': '动',
  '勵': '励', '勁': '劲', '勞': '劳', '勢': '势', '勳': '勋', '勻': '匀', '區': '区', '醫': '医',
  '華': '华', '協': '协', '單': '单', '賣': '卖', '盧': '卢', '衛': '卫', '卻': '却', '廠': '厂',
  '廳': '厅', '歷': '历', '厲': '厉', '壓': '压', '厭': '厌', '廁': '厕', '參': '参', '雙': '双',
  '發': '发', '變': '变', '敘': '叙', '葉': '叶', '號': '号', '嘆': '叹', '嘰': '叽', '嚇': '吓',
  '嗎': '吗', '噸': '吨', '聽': '听', '啟': '启', '吳': '吴', '吶': '呐', '嘔': '呕', '員': '员',
  '嗆': '呛', '嗚': '呜', '詠': '咏', '響': '响', '啞': '哑', '喚': '唤', '喲': '哟', '嘗': '尝',
  '嘩': '哗', '噴': '喷', '噓': '嘘', '囑': '嘱', '囉': '啰', '團': '团', '園': '园', '圍': '围',
  '國': '国', '圖': '图', '圓': '圆', '聖': '圣', '場': '场', '壞': '坏', '塊': '块', '堅': '坚',
  '壇': '坛', '執': '执', '塵': '尘', '墊': '垫', '墜': '坠', '墮': '堕', '壘': '垒', '壯': '壮',
  '聲': '声', '殼': '壳', '壺': '壶', '處': '处', '備': '备', '復': '复', '夠': '够', '頭': '头',
  '誇': '夸', '夾': '夹', '奪': '夺', '奮': '奋', '獎': '奖', '奧': '奥', '妝': '妆', '婦': '妇',
  '媽': '妈', '娛': '娱', '婁': '娄', '嬌': '娇', '嬰': '婴', '孫': '孙', '學': '学', '孿': '孪',
  '寧': '宁', '寶': '宝', '實': '实', '寵': '宠', '審': '审', '憲': '宪', '寬': '宽', '賓': '宾',
  '對': '对', '尋': '寻', '導': '导', '壽': '寿', '將': '将', '爾': '尔', '堯': '尧', '盡': '尽',
  '層': '层', '屬': '属', '島': '岛', '峽': '峡', '嶺': '岭', '嶽': '岳', '巔': '巅', '幣': '币',
  '帥': '帅', '師': '师', '帳': '帐', '帶': '带', '幀': '帧', '幫': '帮', '幹': '干', '並': '并',
  '廣': '广', '莊': '庄', '慶': '庆', '庫': '库', '應': '应', '廟': '庙', '龐': '庞', '廢': '废',
  '開': '开', '異': '异', '棄': '弃', '張': '张', '強': '强', '彈': '弹', '歸': '归', '當': '当',
  '錄': '录', '彥': '彦', '徹': '彻', '徑': '径', '徵': '征', '後': '后', '態': '态', '懷': '怀',
  '憐': '怜', '總': '总', '戀': '恋', '懇': '恳', '惡': '恶', '惱': '恼', '驚': '惊', '懼': '惧',
  '慘': '惨', '懲': '惩', '慣': '惯', '懶': '懒', '憂': '忧', '憑': '凭', '懸': '悬', '懺': '忏',
  '戲': '戏', '戰': '战', '戶': '户', '撲': '扑', '擴': '扩', '掃': '扫', '揚': '扬', '擾': '扰',
  '撫': '抚', '拋': '抛', '搶': '抢', '護': '护', '報': '报', '擔': '担', '擬': '拟', '擁': '拥',
  '擇': '择', '擋': '挡', '掙': '挣', '擠': '挤', '揮': '挥', '撈': '捞', '損': '损', '撿': '捡',
  '換': '换', '據': '据', '掛': '挂', '採': '采', '搖': '摇', '攜': '携', '攝': '摄', '擺': '摆',
  '攤': '摊', '敵': '敌', '數': '数', '斂': '敛', '斷': '断', '無': '无', '舊': '旧', '時': '时',
  '曠': '旷', '晝': '昼', '顯': '显', '晉': '晋', '曬': '晒', '曉': '晓', '暫': '暂', '暈': '晕',
  '暉': '晖', '暢': '畅', '朧': '胧', '術': '术', '機': '机', '殺': '杀', '雜': '杂', '權': '权',
  '條': '条', '來': '来', '楊': '杨', '傑': '杰', '極': '极', '構': '构', '槍': '枪', '楓': '枫',
  '標': '标', '樹': '树', '樣': '样', '橋': '桥', '檔': '档', '檢': '检', '櫻': '樱', '歡': '欢',
  '歐': '欧', '殲': '歼', '殘': '残', '毀': '毁', '氣': '气', '氫': '氢', '漢': '汉', '湯': '汤',
  '沒': '没', '澤': '泽', '潔': '洁', '淺': '浅', '測': '测', '濟': '济', '濤': '涛', '濫': '滥',
  '濱': '滨', '灘': '滩', '溫': '温', '準': '准', '溝': '沟', '滅': '灭', '滿': '满', '漁': '渔',
  '滾': '滚', '漲': '涨', '漸': '渐', '漿': '浆', '潑': '泼', '潛': '潜', '潤': '润', '濃': '浓',
  '濕': '湿', '灣': '湾', '燈': '灯', '靈': '灵', '災': '灾', '燦': '灿', '點': '点', '煉': '炼',
  '熱': '热', '燒': '烧', '營': '营', '愛': '爱', '爺': '爷', '牆': '墙', '獨': '独', '獵': '猎',
  '豬': '猪', '貓': '猫', '獻': '献', '環': '环', '現': '现', '電': '电', '畫': '画', '瘋': '疯',
  '監': '监', '盤': '盘', '睜': '睁', '瞞': '瞒', '瞭': '了', '碼': '码', '確': '确', '離': '离',
  '種': '种', '稱': '称', '積': '积', '穩': '稳', '窮': '穷', '窺': '窥', '竅': '窍', '競': '竞',
  '筆': '笔', '築': '筑', '簡': '简', '簽': '签', '籃': '篮', '籌': '筹', '紅': '红', '約': '约',
  '級': '级', '紀': '纪', '純': '纯', '紙': '纸', '紛': '纷', '納': '纳', '紐': '纽', '線': '线',
  '組': '组', '細': '细', '終': '终', '結': '结', '絕': '绝', '給': '给', '統': '统', '經': '经',
  '綜': '综', '綠': '绿', '維': '维', '網': '网', '緊': '紧', '綿': '绵', '緒': '绪', '續': '续',
  '繪': '绘', '績': '绩', '織': '织', '繞': '绕', '繩': '绳', '繼': '继', '罰': '罚', '罷': '罢',
  '羅': '罗', '聯': '联', '聰': '聪', '職': '职', '肅': '肃', '勝': '胜', '腦': '脑', '臉': '脸',
  '腳': '脚', '脫': '脱', '膩': '腻', '膠': '胶', '臟': '脏', '臺': '台', '艦': '舰', '艙': '舱',
  '節': '节', '範': '范', '榮': '荣', '藥': '药', '著': '着', '蓋': '盖', '藍': '蓝', '蘇': '苏',
  '虛': '虚', '蟲': '虫', '衝': '冲', '補': '补', '裝': '装', '裡': '里', '製': '制', '複': '复',
  '褲': '裤', '見': '见', '觀': '观', '規': '规', '視': '视', '覺': '觉', '覽': '览', '觸': '触',
  '計': '计', '訂': '订', '訊': '讯', '討': '讨', '訓': '训', '記': '记', '設': '设', '許': '许',
  '訴': '诉', '評': '评', '詞': '词', '試': '试', '詩': '诗', '話': '话', '該': '该', '詳': '详',
  '語': '语', '誤': '误', '說': '说', '請': '请', '諸': '诸', '諾': '诺', '讀': '读', '課': '课',
  '誰': '谁', '調': '调', '談': '谈', '論': '论', '謎': '谜', '謝': '谢', '講': '讲', '證': '证',
  '識': '识', '譯': '译', '議': '议', '譽': '誉', '讚': '赞', '讓': '让', '豈': '岂', '貝': '贝',
  '貞': '贞', '負': '负', '財': '财', '貢': '贡', '貧': '贫', '貨': '货', '責': '责', '貴': '贵',
  '費': '费', '貼': '贴', '賀': '贺', '資': '资', '賞': '赏', '質': '质', '賴': '赖', '賺': '赚',
  '賽': '赛', '贊': '赞', '贈': '赠', '贏': '赢', '趕': '赶', '趙': '赵', '趨': '趋', '躍': '跃',
  '轉': '转', '輪': '轮', '軟': '软', '輕': '轻', '載': '载', '較': '较', '輔': '辅', '輛': '辆',
  '輩': '辈', '輝': '辉', '輯': '辑', '輸': '输', '辭': '辞', '辯': '辩', '邊': '边', '達': '达',
  '違': '违', '連': '连', '進': '进', '運': '运', '過': '过', '適': '适', '選': '选', '遺': '遗',
  '遙': '遥', '還': '还', '這': '这', '鄰': '邻', '鄭': '郑', '醬': '酱', '釋': '释', '針': '针',
  '釣': '钓', '鈴': '铃', '鐵': '铁', '銀': '银', '銅': '铜', '銘': '铭', '銷': '销', '鋒': '锋',
  '錯': '错', '鋼': '钢', '錢': '钱', '錦': '锦', '鍵': '键', '鍾': '钟', '鎮': '镇', '鏡': '镜',
  '鏈': '链', '鎖': '锁', '鐘': '钟', '鑽': '钻', '長': '长', '門': '门', '閃': '闪', '閉': '闭',
  '問': '问', '閒': '闲', '間': '间', '聞': '闻', '閱': '阅', '隊': '队', '階': '阶', '際': '际',
  '陸': '陆', '陳': '陈', '陽': '阳', '陰': '阴', '陣': '阵', '險': '险', '隨': '随', '隱': '隐',
  '難': '难', '隻': '只', '雞': '鸡', '霧': '雾', '靜': '静', '頁': '页', '頂': '顶', '項': '项',
  '順': '顺', '須': '须', '預': '预', '頑': '顽', '頓': '顿', '領': '领', '頻': '频', '題': '题',
  '額': '额', '顏': '颜', '願': '愿', '類': '类', '顧': '顾', '風': '风', '飄': '飘', '飛': '飞',
  '飯': '饭', '飲': '饮', '飾': '饰', '飽': '饱', '餅': '饼', '餓': '饿', '館': '馆', '馬': '马',
  '驅': '驱', '駁': '驳', '駐': '驻', '駕': '驾', '驗': '验', '騎': '骑', '騙': '骗', '騷': '骚',
  '驟': '骤', '髮': '发', '鬆': '松', '鬥': '斗', '鬧': '闹', '鬱': '郁', '魚': '鱼', '魯': '鲁',
  '鮮': '鲜', '鯉': '鲤', '鯨': '鲸', '鳥': '鸟', '鳴': '鸣', '鴨': '鸭', '鴻': '鸿', '鵝': '鹅',
  '鷹': '鹰', '鹽': '盐', '麥': '麦', '麵': '面', '黃': '黄', '齊': '齐', '齒': '齿', '齡': '龄',
  '龍': '龙', '龜': '龟',
};

String simplifyTraditional(String text) {
  final buffer = StringBuffer();
  var changed = false;
  for (var i = 0; i < text.length; i++) {
    final ch = text[i];
    final mapped = _tradToSimp[ch];
    if (mapped != null) {
      buffer.write(mapped);
      changed = true;
    } else {
      buffer.write(ch);
    }
  }
  return changed ? buffer.toString() : text;
}

class EpisodeMatch {
  const EpisodeMatch(this.id, this.series, this.episode);
  final int id;
  final String series, episode;
  String get label => '$series · $episode';
}

typedef CommentRequest = Future<Json> Function(
  Uri uri,
  Map<String, String> headers,
);

/// 只响应用户主动发起的检索与读取。应用凭据仅保留在当前进程内。
class DandanClient {
  DandanClient(String appId, String secret, {CommentRequest? request})
    : _id = appId.trim(),
      _secret = secret.trim(),
      _send = request ?? _fetch;
  final String _id, _secret;
  final CommentRequest _send;
  final _results = <int, ({DateTime date, List<TimedComment> data})>{};
  final _searches = <String, ({DateTime date, List<EpisodeMatch> data})>{};
  static const ttl = Duration(hours: 2);
  static Future<Json> _fetch(Uri url, Map<String, String> headers) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 6);
    Future<Json> send() async {
      final req = await client.getUrl(url);
      req.followRedirects = false;
      headers.forEach((key, value) => req.headers.set(key, value));
      final res = await req.close();
      if (res.statusCode != 200) throw HttpException('HTTP ${res.statusCode}');
      final bytes = <int>[];
      await for (final chunk in res) {
        if (bytes.length + chunk.length > 10 * 1024 * 1024) {
          throw const FormatException('弹幕响应过大');
        }
        bytes.addAll(chunk);
      }
      final result = jsonDecode(utf8.decode(bytes));
      if (result is! Json) throw const FormatException('响应格式无效');
      return result;
    }

    try {
      return await send().timeout(const Duration(seconds: 16));
    } finally {
      client.close(force: true);
    }
  }

  Future<Json> _get(String path, Map<String, String> params) async {
    if (_id.isEmpty || _secret.isEmpty) throw StateError('未配置弹弹play');
    final uri = Uri.https('api.dandanplay.net', path, params);
    final time = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final signature = base64Encode(
      sha256.convert(utf8.encode('$_id$time${uri.path}$_secret')).bytes,
    );
    final result = await _send(uri, {
      'X-AppId': _id,
      'X-Timestamp': '$time',
      'X-Signature': signature,
      'Accept': 'application/json',
    });
    if (result['success'] == false) throw const HttpException('服务拒绝了请求');
    return result;
  }

  Future<List<EpisodeMatch>> search(String name, {bool cache = true}) async {
    final query = name.trim();
    if (query.isEmpty) return [];
    final previous = _searches[query];
    if (cache &&
        previous != null &&
        DateTime.now().difference(previous.date) < ttl) {
      return previous.data;
    }
    final json = await _get('/api/v2/search/episodes', {
      'anime': query,
      'v2': 'true',
    });
    final matches = <int, EpisodeMatch>{};
    if (json['animes'] is! List) throw const FormatException('无效搜索结果');
    for (final anime in (json['animes'] as List).whereType<Json>()) {
      final episodes = anime['episodes'];
      if (episodes is! List) continue;
      for (final ep in episodes.whereType<Json>()) {
        final id = int.tryParse('${ep['episodeId']}');
        if (id == null || id <= 0) continue;
        matches[id] = EpisodeMatch(
          id,
          '${anime['animeTitle'] ?? query}',
          '${ep['episodeTitle'] ?? id}',
        );
      }
    }
    final data = matches.values.toList();
    if (cache) {
      if (_searches.length >= 8) _searches.remove(_searches.keys.first);
      _searches[query] = (date: DateTime.now(), data: data);
    }
    return data;
  }

  Future<List<TimedComment>> comments(int id, {bool cache = true}) async {
    if (id <= 0) throw const FormatException('无效的剧集编号');
    final previous = _results[id];
    if (cache &&
        previous != null &&
        DateTime.now().difference(previous.date) < ttl) {
      return previous.data;
    }
    final json = await _get('/api/v2/comment/$id', {'withRelated': 'true'});
    final data = parseComments(json['comments']);
    if (cache) {
      if (_results.length >= 4) _results.remove(_results.keys.first);
      _results[id] = (date: DateTime.now(), data: data);
    }
    return data;
  }
}
