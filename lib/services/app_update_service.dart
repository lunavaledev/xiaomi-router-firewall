/// 从 GitHub Releases 检查、下载并触发桌面端更新。
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

class ReleaseAsset {
  const ReleaseAsset({
    required this.name,
    required this.browserDownloadUrl,
    required this.size,
  });

  final String name;
  final String browserDownloadUrl;
  final int size;
}

class AppRelease {
  const AppRelease({
    required this.tagName,
    required this.version,
    required this.name,
    required this.body,
    required this.htmlUrl,
    required this.assets,
  });

  final String tagName;
  final String version;
  final String name;
  final String body;
  final String htmlUrl;
  final List<ReleaseAsset> assets;
}

class AppUpdateService {
  AppUpdateService({
    this.owner = 'lunavaledev',
    this.repo = 'xiaomi-router-firewall',
    HttpClient? client,
  }) : _client = client ?? HttpClient();

  static const userAgent = 'xiaomi-router-firewall';

  final String owner;
  final String repo;
  final HttpClient _client;

  Uri get latestReleaseUri =>
      Uri.https('api.github.com', '/repos/$owner/$repo/releases/latest');

  /// 比较 x.y.z（忽略前缀 v 与 +build）。正数表示 a > b。
  static int compareVersions(String a, String b) {
    final pa = _parts(a);
    final pb = _parts(b);
    final n = pa.length > pb.length ? pa.length : pb.length;
    for (var i = 0; i < n; i++) {
      final x = i < pa.length ? pa[i] : 0;
      final y = i < pb.length ? pb[i] : 0;
      if (x != y) return x - y;
    }
    return 0;
  }

  static List<int> _parts(String raw) {
    var s = raw.trim();
    if (s.startsWith('v') || s.startsWith('V')) s = s.substring(1);
    final plus = s.indexOf('+');
    if (plus >= 0) s = s.substring(0, plus);
    final dash = s.indexOf('-');
    if (dash >= 0) s = s.substring(0, dash);
    return s
        .split('.')
        .map((e) => int.tryParse(e.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0)
        .toList();
  }

  static String normalizeVersion(String raw) {
    var s = raw.trim();
    if (s.startsWith('v') || s.startsWith('V')) s = s.substring(1);
    final plus = s.indexOf('+');
    if (plus >= 0) s = s.substring(0, plus);
    return s;
  }

  Future<AppRelease> fetchLatest() async {
    final req = await _client.getUrl(latestReleaseUri);
    req.headers.set(HttpHeaders.userAgentHeader, userAgent);
    req.headers.set(HttpHeaders.acceptHeader, 'application/vnd.github+json');
    final resp = await req.close();
    final body = await resp.transform(utf8.decoder).join();
    if (resp.statusCode == 404) {
      throw StateError('GitHub 上还没有 Release');
    }
    if (resp.statusCode != 200) {
      throw StateError('检查更新失败（HTTP ${resp.statusCode}）');
    }
    final json = jsonDecode(body);
    if (json is! Map<String, dynamic>) {
      throw StateError('GitHub 返回格式无法解析');
    }
    return parseReleaseJson(json);
  }

  static AppRelease parseReleaseJson(Map<String, dynamic> json) {
    final tag = (json['tag_name'] as String? ?? '').trim();
    final assetsRaw = json['assets'];
    final assets = <ReleaseAsset>[];
    if (assetsRaw is List) {
      for (final item in assetsRaw) {
        if (item is! Map) continue;
        final name = '${item['name'] ?? ''}';
        final url = '${item['browser_download_url'] ?? ''}';
        if (name.isEmpty || url.isEmpty) continue;
        assets.add(ReleaseAsset(
          name: name,
          browserDownloadUrl: url,
          size: (item['size'] as num?)?.toInt() ?? 0,
        ));
      }
    }
    return AppRelease(
      tagName: tag,
      version: normalizeVersion(tag),
      name: (json['name'] as String? ?? tag).trim(),
      body: (json['body'] as String? ?? '').trim(),
      htmlUrl: (json['html_url'] as String? ?? '').trim(),
      assets: assets,
    );
  }

  static ReleaseAsset? pickAsset(Iterable<ReleaseAsset> assets) {
    final platform = Platform.isWindows
        ? 'windows'
        : Platform.isMacOS
            ? 'macos'
            : Platform.isLinux
                ? 'linux'
                : '';
    return pickAssetFor(platform, assets);
  }

  static ReleaseAsset? pickAssetFor(String platform, Iterable<ReleaseAsset> assets) {
    final ext = switch (platform) {
      'windows' => '.exe',
      'macos' => '.dmg',
      'linux' => '.deb',
      _ => '',
    };
    if (ext.isEmpty) return null;
    for (final a in assets) {
      if (a.name.toLowerCase().endsWith(ext)) return a;
    }
    return null;
  }

  Future<File> downloadAsset(
    ReleaseAsset asset, {
    void Function(int received, int total)? onProgress,
  }) async {
    final dir = await getTemporaryDirectory();
    final dest = File('${dir.path}${Platform.pathSeparator}${asset.name}');
    if (await dest.exists()) {
      await dest.delete();
    }

    final uri = Uri.parse(asset.browserDownloadUrl);
    final req = await _client.getUrl(uri);
    req.followRedirects = true;
    req.maxRedirects = 8;
    req.headers.set(HttpHeaders.userAgentHeader, userAgent);
    req.headers.set(HttpHeaders.acceptHeader, 'application/octet-stream');
    final resp = await req.close();
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw StateError('下载失败（HTTP ${resp.statusCode}）');
    }
    final total = resp.contentLength > 0 ? resp.contentLength : asset.size;
    var received = 0;
    final sink = dest.openWrite();
    try {
      await for (final chunk in resp) {
        sink.add(chunk);
        received += chunk.length;
        onProgress?.call(received, total);
      }
      await sink.flush();
    } finally {
      await sink.close();
    }
    return dest;
  }

  /// 拉起安装程序；成功启动后调用方应退出进程。
  Future<void> launchInstaller(File file) async {
    final path = file.path;
    if (!await file.exists()) {
      throw StateError('安装包不存在');
    }
    if (Platform.isWindows) {
      await Process.start(
        path,
        const ['/SILENT', '/CLOSEAPPLICATIONS', '/NORESTART', '/RESTARTAPPLICATIONS'],
        mode: ProcessStartMode.detached,
      );
      return;
    }
    if (Platform.isMacOS) {
      await _launchMacos(file);
      return;
    }
    if (Platform.isLinux) {
      await Process.start('xdg-open', [path], mode: ProcessStartMode.detached);
      return;
    }
    throw StateError('当前系统暂不支持应用内更新');
  }

  Future<void> _launchMacos(File dmg) async {
    final dest = currentMacosAppBundle();
    if (dest == null) {
      await Process.start('open', [dmg.path], mode: ProcessStartMode.detached);
      return;
    }
    final script = await rootBundle.loadString('assets/update/apply_macos.sh');
    final scriptFile = File('${dmg.parent.path}${Platform.pathSeparator}xrf-apply-update.sh');
    await scriptFile.writeAsString(script);
    await Process.run('chmod', ['+x', scriptFile.path]);
    await Process.start(
      '/bin/bash',
      [scriptFile.path, dmg.path, dest.path],
      mode: ProcessStartMode.detached,
    );
  }

  static Directory? currentMacosAppBundle() {
    if (!Platform.isMacOS) return null;
    var dir = File(Platform.resolvedExecutable).parent;
    for (var i = 0; i < 4; i++) {
      if (dir.path.endsWith('.app')) return dir;
      dir = dir.parent;
    }
    return null;
  }
}
