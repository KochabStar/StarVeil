import 'dart:async';

import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, TargetPlatform;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

const _channel = MethodChannel('app.starveil/window');

class WindowControlsScope extends InheritedWidget {
  const WindowControlsScope({
    super.key,
    required this.showAll,
    required super.child,
  });

  final bool showAll;

  static bool showAllOf(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<WindowControlsScope>()
          ?.showAll ??
      true;

  @override
  bool updateShouldNotify(WindowControlsScope oldWidget) =>
      showAll != oldWidget.showAll;
}

class WindowDragArea extends StatelessWidget {
  const WindowDragArea({super.key, required this.child, this.height});
  final Widget child;
  final double? height;

  @override
  Widget build(BuildContext context) =>
      defaultTargetPlatform == TargetPlatform.windows
      ? GestureDetector(
          key: const ValueKey('window-drag-area'),
          behavior: HitTestBehavior.opaque,
          excludeFromSemantics: true,
          onPanStart: (_) => _invoke('drag'),
          onDoubleTap: () => _invoke('maximize'),
          onSecondaryTapUp: (_) => _invoke('menu'),
          child: SizedBox(
            height: height,
            width: double.infinity,
            child: Align(alignment: Alignment.centerLeft, child: child),
          ),
        )
      : child;
}

class WindowControlButtons extends StatelessWidget {
  const WindowControlButtons({super.key, this.foregroundColor});
  final Color? foregroundColor;

  @override
  Widget build(BuildContext context) =>
      defaultTargetPlatform == TargetPlatform.windows
      ? _WindowButtons(foregroundColor: foregroundColor)
      : const SizedBox.shrink();
}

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
  Color? backgroundColor,
  Color? foregroundColor,
}) {
  final desktop = defaultTargetPlatform == TargetPlatform.windows;
  return AppBar(
    primary: primary,
    automaticallyImplyLeading: automaticallyImplyLeading,
    toolbarHeight: toolbarHeight,
    titleSpacing: titleSpacing,
    backgroundColor: backgroundColor,
    foregroundColor: foregroundColor,
    elevation: 0,
    scrolledUnderElevation: 0,
    leading: leading,
    bottom: bottom,
    title: WindowDragArea(
      height: toolbarHeight ?? kToolbarHeight,
      child: title,
    ),
    actions: desktop
        ? [...?actions, _WindowButtons(foregroundColor: foregroundColor)]
        : actions,
  );
}

Future<Object?> _invoke(String method, [Object? arguments]) async {
  try {
    return await _channel.invokeMethod<Object>(method, arguments);
  } on MissingPluginException {
    // 非 Windows 宿主运行组件测试时没有原生窗口。
    return null;
  } on PlatformException {
    // 窗口销毁时可能仍有排队中的命令。
    return null;
  }
}

Future<void> setWindowAlwaysOnTop(bool enabled) async {
  if (defaultTargetPlatform != TargetPlatform.windows) return;
  await _invoke('setAlwaysOnTop', enabled);
}

// 应用只有一个顶层窗口，所有路由共享最大化状态。
final _maximized = _watchWindow();
ValueNotifier<bool> _watchWindow() {
  final value = ValueNotifier(false);
  var notified = false;
  _channel.setMethodCallHandler((call) async {
    if (call.method == 'maximized' && call.arguments is bool) {
      notified = true;
      value.value = call.arguments as bool;
    }
  });
  unawaited(
    _invoke('isMaximized').then<void>((v) {
      if (!notified && v is bool) value.value = v;
    }),
  );
  return value;
}

class _WindowButtons extends StatefulWidget {
  const _WindowButtons({this.foregroundColor});
  final Color? foregroundColor;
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
                : (widget.foregroundColor != null
                      ? Colors.white12
                      : Theme.of(context).colorScheme.surfaceContainerHigh),
            child: Icon(
              icon,
              size: 16,
              color: close
                  ? hoverClose
                        ? Colors.white
                        : widget.foregroundColor ??
                              Theme.of(context).colorScheme.onSurface
                  : widget.foregroundColor?.withValues(alpha: .85) ??
                        Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final showAll = WindowControlsScope.showAllOf(context);
    return Padding(
      padding: const EdgeInsets.only(right: 5),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (showAll && MediaQuery.sizeOf(context).width >= 500) ...[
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
}
