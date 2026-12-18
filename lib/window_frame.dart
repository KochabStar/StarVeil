import 'dart:async';

import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, TargetPlatform;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

const _channel = MethodChannel('app.starveil/window');

// 使用页面原有工具栏，不额外占用一行高度。拖动区域与操作按钮分离。
AppBar windowBar({
  required Widget title,
  Widget? leading,
  List<Widget>? actions,
  bool primary = true,
  bool automaticallyImplyLeading = true,
  double? toolbarHeight,
  double? titleSpacing,
  PreferredSizeWidget? bottom,
}) {
  final desktop = defaultTargetPlatform == TargetPlatform.windows;
  return AppBar(
    primary: primary,
    automaticallyImplyLeading: automaticallyImplyLeading,
    toolbarHeight: toolbarHeight,
    titleSpacing: titleSpacing,
    leading: leading,
    bottom: bottom,
    title: desktop
        ? GestureDetector(
            key: const ValueKey('window-drag-area'),
            behavior: HitTestBehavior.opaque,
            excludeFromSemantics: true,
            onPanStart: (_) => _invoke('drag'),
            onDoubleTap: () => _invoke('maximize'),
            onSecondaryTapUp: (_) => _invoke('menu'),
            child: SizedBox(
              height: toolbarHeight ?? kToolbarHeight,
              width: double.infinity,
              child: Align(alignment: Alignment.centerLeft, child: title),
            ),
          )
        : title,
    actions: desktop ? [...?actions, const _WindowButtons()] : actions,
  );
}

Future<void> _invoke(String method) async {
  try {
    await _channel.invokeMethod<void>(method);
  } on MissingPluginException {
    // 非 Windows 宿主运行组件测试时没有原生窗口。
  }
}

// 应用只有一个顶层窗口，所有路由共享最大化状态。
final _maximized = _watchWindow();
ValueNotifier<bool> _watchWindow() {
  final value = ValueNotifier(false);
  _channel.setMethodCallHandler((call) async {
    if (call.method == 'maximized' && call.arguments is bool) {
      value.value = call.arguments as bool;
    }
  });
  unawaited(
    _channel
        .invokeMethod<bool>('isMaximized')
        .then<void>((v) {
          if (v != null) value.value = v;
        })
        .onError<MissingPluginException>((_, _) {}),
  );
  return value;
}

class _WindowButtons extends StatefulWidget {
  const _WindowButtons();
  @override
  State<_WindowButtons> createState() => _WindowButtonsState();
}

class _WindowButtonsState extends State<_WindowButtons> {
  bool hoverClose = false;

  Widget button(
    String tooltip,
    IconData icon,
    String method, {
    bool close = false,
  }) => SizedBox(
    width: 42,
    height: 38,
    child: Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.transparent,
        child: MouseRegion(
          onEnter: close ? (_) => setState(() => hoverClose = true) : null,
          onExit: close ? (_) => setState(() => hoverClose = false) : null,
          child: InkWell(
            onTap: () => _invoke(method),
            borderRadius: BorderRadius.circular(5),
            hoverColor: close
                ? const Color(0xffc42b1c)
                : Theme.of(context).colorScheme.surfaceContainerHigh,
            child: Icon(
              icon,
              size: 16,
              color: close
                  ? hoverClose
                        ? Colors.white
                        : Theme.of(context).colorScheme.onSurface
                  : Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(right: 5),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (MediaQuery.sizeOf(context).width >= 500) ...[
          button('最小化', Icons.remove, 'minimize'),
          ValueListenableBuilder<bool>(
            valueListenable: _maximized,
            builder: (context, maximized, _) => button(
              maximized ? '还原' : '最大化',
              maximized ? Icons.filter_none : Icons.crop_square,
              'maximize',
            ),
          ),
        ],
        button('关闭窗口', Icons.close, 'close', close: true),
      ],
    ),
  );
}
