/// 小米路由器：由设备 SN 推算 SSH/Telnet 初始 root 密码。
///
/// 算法来自固件 `mkxqimage` 中的历史盐值（社区公开）：
/// `MD5(SN + salt).hexdigest[:8]`
library;

import 'dart:convert';

import 'package:crypto/crypto.dart';

class SnRootPasswordResult {
  const SnRootPasswordResult({
    required this.sn,
    required this.password,
    required this.salt,
    required this.variant,
  });

  final String sn;
  final String password;
  final String salt;

  /// `r1d`（SN 不含 `/`）或 `common`（SN 含 `/`）。
  final String variant;
}

class SnRootPassword {
  SnRootPassword._();

  /// R1D 等无斜杠 SN。
  static const saltR1d = 'A2E371B0-B34B-48A5-8C40-A7133F3B5D88';

  /// 绝大多数机型（SN 含 `/`）。等价于固件盐分段反转后的结果。
  static const saltCommon = '6d2df50a-250f-4a30-a5e6-d44fb0960aa0';

  /// 规范化 SN：去空白，保留中间 `/`。
  static String normalize(String raw) => raw.trim();

  static bool looksLikeSn(String raw) {
    final sn = normalize(raw);
    if (sn.isEmpty || sn.length < 6 || sn.length > 64) return false;
    // 常见：纯数字 / 或 数字/字母数字
    return RegExp(r'^[0-9A-Za-z][0-9A-Za-z/_-]{4,}$').hasMatch(sn);
  }

  static String saltFor(String sn) => sn.contains('/') ? saltCommon : saltR1d;

  static String variantFor(String sn) => sn.contains('/') ? 'common' : 'r1d';

  /// 计算初始 root 密码（8 位小写 hex）。
  static SnRootPasswordResult? calculate(String rawSn) {
    final sn = normalize(rawSn);
    if (!looksLikeSn(sn)) return null;
    final salt = saltFor(sn);
    final digest = md5.convert(utf8.encode(sn + salt)).toString();
    return SnRootPasswordResult(
      sn: sn,
      password: digest.substring(0, 8),
      salt: salt,
      variant: variantFor(sn),
    );
  }
}
