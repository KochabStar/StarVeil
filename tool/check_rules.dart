import 'dart:io';

// 从客户端复用已解析的依赖。规则仓库只执行离线检查，不生成或改写文件。
Future<void> main(List<String> args) async {
  final client = File.fromUri(Platform.script).parent.parent;
  final rules = args.isEmpty
      ? Directory.fromUri(client.parent.uri.resolve('StarVeilRules/'))
      : Directory(args.first).absolute;
  final packages = File.fromUri(
    client.uri.resolve('.dart_tool/package_config.json'),
  );
  if (args.length > 1 || !rules.existsSync() || !packages.existsSync()) {
    stderr.writeln('请先解析客户端依赖，再运行 dart tool/check_rules.dart [规则仓库目录]');
    exitCode = 64;
    return;
  }
  for (final command in [
    ['build.dart', '--check'],
    ['--packages=${packages.path}', 'test/rule_repository_test.dart'],
    ['--packages=${packages.path}', 'test/access_issue_test.dart'],
  ]) {
    final run = await Process.start(
      Platform.resolvedExecutable,
      command,
      workingDirectory: rules.path,
      mode: ProcessStartMode.inheritStdio,
    );
    final status = await run.exitCode;
    if (status != 0) {
      exitCode = status;
      return;
    }
  }
}
