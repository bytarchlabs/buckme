import 'package:flutter_test/flutter_test.dart';

import 'package:buckme_savings/extensions/ast_bundle_codec.dart';
import 'package:buckme_savings/extensions/slot_support.dart';

void main() {
  group('source bundles', () {
    test('find buildSlot and slotData entry points', () {
      expect(
        sourcesDeclareSlotEntryPoint({
          'main.dart': 'Widget? buildSlot(ctx, slot, args) => null;',
        }),
        isTrue,
      );
      expect(
        sourcesDeclareSlotEntryPoint({
          'lib/extra.dart': 'String? slotData(String slot, String args) => "";',
        }),
        isTrue,
      );
    });

    test('skip bundles without a slot entry point', () {
      expect(
        sourcesDeclareSlotEntryPoint({
          'main.dart': 'Widget build(BuildContext context) => const App();',
          'main.dart.txt': 'buildSlot slotData',
        }),
        isFalse,
      );
    });

    test('source detection is synchronous and does not ask for AST decoding', () {
      expect(
        detectSlotEntryPointLocally({
          'main.dart': 'Widget? buildSlot(ctx, slot, args) => null;',
        }),
        isTrue,
      );
      expect(
        detectSlotEntryPointLocally({'main.dart': 'Widget build(c) => x;'}),
        isFalse,
      );
    });
  });

  group('compiled AST bundles', () {
    String bundleWith(String code) => encodeAstBundleForTest({
          'main.dart': '{"name":"main","code":${_jsonString(code)}}',
        });

    test('find a slot entry point in the decoded module JSON', () {
      expect(
        astBundleDeclaresSlotEntryPoint(
          bundleWith('Widget? buildSlot(ctx, slot, args) => null;'),
        ),
        isTrue,
      );
      expect(
        astBundleDeclaresSlotEntryPoint(
          bundleWith('String? slotData(String slot, String args) => null;'),
        ),
        isTrue,
      );
    });

    test('skip bundles that only implement build', () {
      expect(
        astBundleDeclaresSlotEntryPoint(
          bundleWith('Widget build(BuildContext context) => const App();'),
        ),
        isFalse,
      );
    });

    test('unknown/corrupt bundles fail open', () {
      expect(astBundleDeclaresSlotEntryPoint('not base64!'), isTrue);
      expect(astBundleDeclaresSlotEntryPoint(''), isFalse);
    });

    test('AST detection is left to the background isolate', () {
      expect(
        detectSlotEntryPointLocally({
          kAstBundleSourceKey: bundleWith('Widget build(c) => x;'),
        }),
        isNull,
      );
    });
  });
}

String _jsonString(String value) =>
    '"${value.replaceAll(r'\', r'\\').replaceAll('"', r'\"').replaceAll('\n', r'\n')}"';
