// deep_links_v1: a link opens a screen; it never writes, never starts a
// recording, and never trusts a parameter. Synthetic values only.
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/hs/deep_link.dart';

void main() {
  HsLink p(String s) => hsParseDeepLink(s);

  group('healthsupreme://', () {
    test('today and the bare scheme are Home', () {
      expect(p('healthsupreme://today').kind, HsLinkKind.home);
      expect(p('healthsupreme://').kind, HsLinkKind.home);
      expect(p('healthsupreme:').kind, HsLinkKind.home);
    });
    test('a valid session id', () {
      final l = p('healthsupreme://session/run-0001-abcd');
      expect(l.kind, HsLinkKind.session);
      expect(l.id, 'run-0001-abcd');
    });
    test('ids at the 8 and 64 character edges', () {
      expect(p('healthsupreme://session/${'a' * 8}').kind, HsLinkKind.session);
      expect(p('healthsupreme://session/${'a' * 64}').kind, HsLinkKind.session);
      expect(p('healthsupreme://session/${'a' * 7}').kind, HsLinkKind.home);
      expect(p('healthsupreme://session/${'a' * 65}').kind, HsLinkKind.home);
    });
    test('a huge id, huge link or nothing at all never throws', () {
      expect(p('healthsupreme://session/${'a' * 100000}').kind, HsLinkKind.none);
      expect(p('healthsupreme://today?x=${'y' * 100000}').kind, HsLinkKind.none);
      expect(p('').kind, HsLinkKind.none);
      expect(hsParseDeepLink(null).kind, HsLinkKind.none);
    });
    test('hostile ids: unicode, traversal, encoded, spaces, extra segments', () {
      for (final s in [
        'healthsupreme://session/%E2%80%AEabcdefgh',
        'healthsupreme://session/\u00e9\u00e9\u00e9\u00e9\u00e9\u00e9\u00e9\u00e9',
        'healthsupreme://session/../../etc/passwd',
        'healthsupreme://session/%2e%2e%2f%2e%2e%2fetc',
        'healthsupreme://session/abc%20defgh',
        'healthsupreme://session/abcdefgh/extra',
        'healthsupreme://session//abcdefgh',
        'healthsupreme://session/abcdefgh%00',
        'healthsupreme://session',
        'healthsupreme://session/',
      ]) {
        expect(p(s).kind, HsLinkKind.home, reason: s);
        expect(p(s).id, isNull, reason: s);
      }
    });
    test('trajectory with and without a valid pillar', () {
      expect(p('healthsupreme://trajectory').kind, HsLinkKind.trajectory);
      expect(p('healthsupreme://trajectory').pillar, isNull);
      for (final x in ['fitter', 'faster', 'healthier']) {
        expect(p('healthsupreme://trajectory?pillar=$x').pillar, x);
      }
      expect(p('healthsupreme://trajectory?pillar=stronger').pillar, isNull);
      expect(p('healthsupreme://trajectory?pillar=FITTER').pillar, isNull);
      expect(p('healthsupreme://trajectory?pillar=fitter&pillar=faster').pillar, isNull);
      expect(p('healthsupreme://trajectory?pillar=${'a' * 5000}').kind, HsLinkKind.none);
      expect(p('healthsupreme://trajectory?pillar=%00').pillar, isNull);
    });
    test('wrong or sneaky host is Home, not a screen', () {
      for (final s in [
        'healthsupreme://evil.example/session/abcdefgh',
        'healthsupreme://settings',
        'healthsupreme://session@today',
        'healthsupreme://today:99',
        'healthsupreme://user:pw@today',
        'healthsupreme://TODAY.evil/',
      ]) {
        expect(p(s).kind, HsLinkKind.home, reason: s);
      }
    });
    test('another scheme is ignored outright', () {
      for (final s in ['https://today', 'http://session/abcdefgh', 'runsupreme://start', 'javascript:alert(1)', 'file:///etc/passwd', 'not a url']) {
        expect(p(s).kind, HsLinkKind.none, reason: s);
      }
    });
    test('scheme case does not matter, unknown params are ignored', () {
      expect(p('HEALTHSUPREME://today?foo=bar#frag').kind, HsLinkKind.home);
      expect(p('healthsupreme://session/abcdefgh?foo=bar').kind, HsLinkKind.session);
    });
  });

  group('runsupreme://start builder', () {
    test('every field valid', () {
      final u = hsRunStartUrl(workout: 'tempo', hrCap: 160, strainCap: 12.5);
      expect(u, 'runsupreme://start?workout=tempo&hr_cap=160&strain_cap=12.5&source=hs');
      final r = hsParseRunStart(u)!;
      expect([r.workout, r.hrCap, r.strainCap, r.fromHs], ['tempo', 160, 12.5, true]);
    });
    test('no fields is still a valid link', () {
      expect(hsRunStartUrl(), 'runsupreme://start?source=hs');
    });
    test('workout must be easy|tempo|long|free', () {
      for (final w in ['easy', 'tempo', 'long', 'free']) {
        expect(hsRunStartUrl(workout: w), contains('workout=$w'));
      }
      expect(hsRunStartUrl(workout: 'sprint'), isNot(contains('workout')));
      expect(hsRunStartUrl(workout: 'easy&hr_cap=1'), isNot(contains('workout')));
    });
    test('caps outside the range are dropped, never sent clamped to a surprise', () {
      expect(hsRunStartUrl(hrCap: 89), isNot(contains('hr_cap')));
      expect(hsRunStartUrl(hrCap: 221), isNot(contains('hr_cap')));
      expect(hsRunStartUrl(hrCap: 90), contains('hr_cap=90'));
      expect(hsRunStartUrl(hrCap: 220), contains('hr_cap=220'));
      expect(hsRunStartUrl(strainCap: -0.1), isNot(contains('strain_cap')));
      expect(hsRunStartUrl(strainCap: 21.1), isNot(contains('strain_cap')));
      expect(hsRunStartUrl(strainCap: double.nan), isNot(contains('strain_cap')));
      expect(hsRunStartUrl(strainCap: double.infinity), isNot(contains('strain_cap')));
      expect(hsRunStartUrl(strainCap: 21), contains('strain_cap=21.0'));
      expect(hsRunStartUrl(strainCap: 0), contains('strain_cap=0.0'));
      // -0.0 is zero, and must still be a link the receiver accepts.
      expect(hsRunStartUrl(strainCap: -0.0), contains('strain_cap=0.0'));
      expect(hsParseRunStart(hsRunStartUrl(strainCap: -0.0))!.strainCap, 0.0);
    });
    test('the receiver rules ignore hostile params one by one', () {
      final r = hsParseRunStart('runsupreme://start?workout=rm&hr_cap=9999&strain_cap=NaN&source=evil')!;
      expect([r.workout, r.hrCap, r.strainCap, r.fromHs], [null, null, null, false]);
      expect(hsParseRunStart('runsupreme://other?workout=easy'), isNull);
      expect(hsParseRunStart('https://start?workout=easy'), isNull);
      expect(hsParseRunStart('runsupreme://start?hr_cap=1e2')!.hrCap, isNull);
      for (final bad in [
        'runsupreme://evil@start?workout=easy',
        'runsupreme://start:99?workout=easy',
        'runsupreme://start/extra?workout=easy',
      ]) {
        expect(hsParseRunStart(bad), isNull, reason: bad);
      }
      expect(hsParseRunStart('runsupreme://start/?workout=easy')!.workout, 'easy');
      expect(hsParseRunStart('runsupreme://start?hr_cap=150&hr_cap=160')!.hrCap, isNull);
    });
  });
}
