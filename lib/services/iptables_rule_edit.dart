/// 现网规则编辑：解析 / 重建 `iptables -S` 参数体。
library;

/// 一条可编辑的 filter 表规则参数（不含 `-A <chain>` / `-R <chain> N` 前缀）。
class IptablesRuleSpec {
  IptablesRuleSpec({
    this.protocol = '',
    this.inIface = '',
    this.outIface = '',
    this.source = '',
    this.destination = '',
    this.target = '',
    this.rest = '',
  });

  /// `-p`
  String protocol;

  /// `-i`
  String inIface;

  /// `-o`
  String outIface;

  /// `-s`
  String source;

  /// `-d`
  String destination;

  /// `-j`
  String target;

  /// 其余匹配（`-m` / `--sport` 等），按原样保留。
  String rest;

  /// 从 `iptables -S` 单行（可含 `-A chain` 前缀）解析。
  factory IptablesRuleSpec.parse(String line, {String? chain}) {
    var s = line.trim();
    if (s.startsWith('-A ')) {
      final parts = s.split(RegExp(r'\s+'));
      if (parts.length >= 2) {
        s = parts.skip(2).join(' ');
      }
    } else if (chain != null && s.startsWith('-A $chain ')) {
      s = s.substring(('-A $chain ').length);
    }

    final tokens = _tokenize(s);
    var protocol = '';
    var inIface = '';
    var outIface = '';
    var source = '';
    var destination = '';
    var target = '';
    final rest = <String>[];

    for (var i = 0; i < tokens.length; i++) {
      final t = tokens[i];
      String? take() {
        if (i + 1 >= tokens.length) return null;
        i += 1;
        return tokens[i];
      }

      switch (t) {
        case '-p':
        case '--protocol':
          protocol = take() ?? '';
          break;
        case '-i':
        case '--in-interface':
          inIface = take() ?? '';
          break;
        case '-o':
        case '--out-interface':
          outIface = take() ?? '';
          break;
        case '-s':
        case '--source':
          source = take() ?? '';
          break;
        case '-d':
        case '--destination':
          destination = take() ?? '';
          break;
        case '-j':
        case '--jump':
          target = take() ?? '';
          break;
        default:
          rest.add(t);
      }
    }

    return IptablesRuleSpec(
      protocol: protocol,
      inIface: inIface,
      outIface: outIface,
      source: source,
      destination: destination,
      target: target,
      rest: rest.join(' '),
    );
  }

  /// 重建供 `iptables -R/-A` 使用的参数串。
  String toArgs() {
    final out = <String>[];
    if (protocol.trim().isNotEmpty) {
      out.addAll(['-p', protocol.trim()]);
    }
    if (inIface.trim().isNotEmpty && inIface.trim() != '*') {
      out.addAll(['-i', inIface.trim()]);
    }
    if (outIface.trim().isNotEmpty && outIface.trim() != '*') {
      out.addAll(['-o', outIface.trim()]);
    }
    if (source.trim().isNotEmpty) {
      out.addAll(['-s', source.trim()]);
    }
    if (destination.trim().isNotEmpty) {
      out.addAll(['-d', destination.trim()]);
    }
    final r = rest.trim();
    if (r.isNotEmpty) out.addAll(_tokenize(r));
    final j = target.trim();
    if (j.isNotEmpty) out.addAll(['-j', j]);
    return out.join(' ');
  }

  /// 校验编辑后的参数是否可安全拼进远程 shell。
  static String? validateArgs(String args) {
    final t = args.trim();
    if (t.isEmpty) return '参数不能为空';
    if (t.contains('\n') || t.contains('\r')) return '参数不能包含换行';
    if (RegExp(r'[;`$]|\|\||&&').hasMatch(t)) {
      return '参数含有不安全的 shell 元字符';
    }
    if (!RegExp(r'(^|\s)-j(\s|$)').hasMatch(t)) {
      return '缺少 -j 目标';
    }
    return null;
  }

  static List<String> _tokenize(String s) {
    final out = <String>[];
    final re = RegExp(r'"([^"]*)"|\S+');
    for (final m in re.allMatches(s.trim())) {
      out.add(m.group(1) ?? m.group(0)!);
    }
    return out;
  }
}

/// 单引号包裹，供远程 shell 安全传参。
String shSingleQuote(String s) => "'${s.replaceAll("'", "'\\''")}'";

/// 校验链名：仅允许常见 iptables 标识符。
bool isSafeIptablesName(String name) =>
    RegExp(r'^[A-Za-z0-9_./+-]+$').hasMatch(name) && !name.contains('..');
