import 'package:flutter_test/flutter_test.dart';
import 'package:xiaomi_router_firewall/services/sn_root_password.dart';

void main() {
  group('SnRootPassword', () {
    test('RB03 SN with slash uses common salt', () {
      final r = SnRootPassword.calculate('36418/K1WX18287');
      expect(r, isNotNull);
      expect(r!.variant, 'common');
      expect(r.salt, SnRootPassword.saltCommon);
      expect(r.password, '1e24d779');
    });

    test('SN without slash uses r1d salt', () {
      final r = SnRootPassword.calculate('561000088888');
      expect(r, isNotNull);
      expect(r!.variant, 'r1d');
      expect(r.salt, SnRootPassword.saltR1d);
      expect(r.password.length, 8);
    });

    test('rejects empty / short input', () {
      expect(SnRootPassword.calculate(''), isNull);
      expect(SnRootPassword.calculate('ab'), isNull);
      expect(SnRootPassword.calculate('   '), isNull);
    });

    test('trims whitespace', () {
      final r = SnRootPassword.calculate('  36418/K1WX18287  ');
      expect(r?.password, '1e24d779');
    });
  });
}
