/// SSH 算法协商策略。
///
/// 小米路由器使用老旧 dropbear，主机密钥仅提供 `ssh-rsa`（SHA-1 签名），
/// KEX 亦可能只支持 `diffie-hellman-group1-sha1`。dartssh2 默认遵循现代
/// OpenSSH 策略禁用 legacy 算法，会在认证前被对端断开
/// （`SSHAuthAbortError: Connection closed before authentication`）。
///
/// 因此这里提供两套算法集：优先现代算法，协商失败时自动回退到兼容模式。
library;

import 'package:dartssh2/dartssh2.dart';

/// 兼容模式算法集：覆盖老旧 dropbear 常见能力。
final SSHAlgorithms legacyAlgorithms = const SSHAlgorithms(
  hostkey: <SSHHostkeyType>[
    SSHHostkeyType.ed25519,
    SSHHostkeyType.rsaSha512,
    SSHHostkeyType.rsaSha256,
    SSHHostkeyType.rsaSha1,
    SSHHostkeyType.ecdsa256,
    SSHHostkeyType.ecdsa384,
    SSHHostkeyType.ecdsa521,
  ],
  kex: <SSHKexType>[
    SSHKexType.x25519Rfc,
    SSHKexType.x25519,
    SSHKexType.nistp521,
    SSHKexType.nistp384,
    SSHKexType.nistp256,
    SSHKexType.dhGexSha256,
    SSHKexType.dh14Sha256,
    SSHKexType.dhGexSha1,
    SSHKexType.dh14Sha1,
    SSHKexType.dh1Sha1,
  ],
  cipher: <SSHCipherType>[
    SSHCipherType.aes256gcm,
    SSHCipherType.aes128gcm,
    SSHCipherType.chacha20poly1305,
    SSHCipherType.aes256ctr,
    SSHCipherType.aes128ctr,
    SSHCipherType.aes256cbc,
    SSHCipherType.aes192cbc,
    SSHCipherType.aes128cbc,
  ],
  mac: <SSHMacType>[
    SSHMacType.hmacSha256Etm,
    SSHMacType.hmacSha512Etm,
    SSHMacType.hmacSha256,
    SSHMacType.hmacSha512,
    SSHMacType.hmacSha1,
    SSHMacType.hmacMd5,
  ],
);
