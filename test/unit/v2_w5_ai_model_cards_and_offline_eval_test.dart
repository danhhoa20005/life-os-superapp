import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:life_os/core/utils/smart_money_split_ai_engine.dart';
import 'package:life_os/core/utils/smart_omni_intent_parser.dart';
import 'package:life_os/core/utils/vietnamese_temporal_and_entity_resolver.dart';
import 'package:life_os/features/financial_ai/data/inference/fasttext_binary_model.dart';
import 'package:life_os/features/financial_ai/data/personalization/confidence_policy_engine.dart';
import 'package:life_os/features/financial_ai/domain/entities/financial_ai_entities.dart';
import 'package:life_os/features/financial_ai/domain/entities/gemini_copilot_entities.dart';
import 'package:life_os/features/voice_assistant/domain/entities/voice_model_package.dart';

String _sha256File(File file) {
  final bytes = file.readAsBytesSync();
  return sha256.convert(bytes).toString().toLowerCase();
}

List<Map<String, dynamic>> _readJsonlRows(String relativePath) {
  final file = File(relativePath);
  expect(file.existsSync(), isTrue, reason: 'Missing dataset $relativePath');
  final lines = file.readAsLinesSync();
  final rows = <Map<String, dynamic>>[];
  for (final line in lines) {
    final trimmed = line.trim();
    if (trimmed.isEmpty) continue;
    final decoded = jsonDecode(trimmed);
    if (decoded is Map<String, dynamic>) {
      rows.add(decoded);
    } else if (decoded is Map) {
      rows.add(Map<String, dynamic>.from(decoded));
    }
  }
  return rows;
}

Set<String> _normalizedTextSet(List<Map<String, dynamic>> rows) {
  final set = <String>{};
  for (final r in rows) {
    final norm = (r['normalized_text'] ?? r['normalized'] ?? '')
        .toString()
        .trim();
    if (norm.isNotEmpty) {
      set.add(norm);
    }
  }
  return set;
}

Set<String> _templateIdSet(List<Map<String, dynamic>> rows) {
  final set = <String>{};
  for (final r in rows) {
    final tpl = (r['template_id'] ?? '').toString().trim();
    if (tpl.isNotEmpty) {
      set.add(tpl);
    }
  }
  return set;
}

void main() {
  const finCardPath = 'docs/upgrade_v2/MODEL_CARDS/vn_financial_fasttext_v1.md';
  const splitCardPath =
      'docs/upgrade_v2/MODEL_CARDS/vn_money_split_fasttext_v1.md';
  const asrAdrPath =
      'docs/upgrade_v2/MODEL_CARDS/offline_asr_status_and_adr.md';
  const evalReportDocPath = 'docs/upgrade_v2/AI_EVALUATION_REPORT.md';

  late String finCardText;
  late String splitCardText;
  late String asrAdrText;
  late String evalReportDocText;

  setUpAll(() {
    finCardText = File(finCardPath).readAsStringSync();
    splitCardText = File(splitCardPath).readAsStringSync();
    asrAdrText = File(asrAdrPath).readAsStringSync();
    evalReportDocText = File(evalReportDocPath).readAsStringSync();
  });

  group('1. Model Cards & AI Governance Documentation Completeness', () {
    test('all 4 governance markdown files exist with required sections', () {
      for (final path in const <String>[
        finCardPath,
        splitCardPath,
        asrAdrPath,
        evalReportDocPath,
      ]) {
        final f = File(path);
        expect(f.existsSync(), isTrue, reason: 'Missing $path');
        expect(f.lengthSync(), greaterThan(1500), reason: 'Too short: $path');
      }

      // Financial classifier model card required sections
      for (final requiredToken in const <String>[
        'vn_financial_fasttext_v1',
        '3.0.0',
        'MIT',
        'Unicode `NFC`',
        'FNV-1a',
        '__ood__',
        'hard_v2_test.jsonl',
        'audit_leakage.py',
        'No Direct Ledger Mutation',
        'PersonalizationRule',
        'NOT RUN',
      ]) {
        expect(
          finCardText,
          contains(requiredToken),
          reason: '$finCardPath missing "$requiredToken"',
        );
      }

      // Money-split classifier model card required sections
      for (final requiredToken in const <String>[
        'vn_money_split_fasttext_v1',
        '2.0.0',
        'MIT',
        'split.equal',
        'alloc.rule_50_30_20',
        '__ood__',
        'BigInt',
        'Hamilton',
        'ParticipantResolutionEngine',
        'ambiguousParticipant',
      ]) {
        expect(
          splitCardText,
          contains(requiredToken),
          reason: '$splitCardPath missing "$requiredToken"',
        );
      }

      // Offline ASR status & ADR required sections
      for (final requiredToken in const <String>[
        'CHƯA TÍCH HỢP ASR OFFLINE THẬT',
        'Sherpa-ONNX',
        'Vosk',
        'Apache-2.0',
        '16 KB',
        'On-Demand',
        'owner_approvals.json',
        'M17.03',
        'M17.07',
        'BLOCKED',
      ]) {
        expect(
          asrAdrText,
          contains(requiredToken),
          reason: '$asrAdrPath missing "$requiredToken"',
        );
      }

      // Master AI Evaluation Report required sections (X08.01..X08.04)
      for (final requiredToken in const <String>[
        'X08.01',
        'X08.02',
        'X08.03',
        'X08.04',
        'audit_leakage.py',
        'Prompt-Injection',
        'GeminiPrivacySanitizer',
        'NOT RUN',
      ]) {
        expect(
          evalReportDocText,
          contains(requiredToken),
          reason: '$evalReportDocPath missing "$requiredToken"',
        );
      }
    });

    test('no private key PEM headers or hardcoded API keys in AI docs', () {
      final pemMarker =
          '-----BEGIN '
          'PRIVATE KEY-----';
      final rsaMarker =
          '-----BEGIN RSA '
          'PRIVATE KEY-----';
      final keyPrefix =
          'AIza'
          'Sy';
      for (final doc in <String>[
        finCardText,
        splitCardText,
        asrAdrText,
        evalReportDocText,
      ]) {
        expect(doc, isNot(contains(pemMarker)));
        expect(doc, isNot(contains(rsaMarker)));
        expect(doc, isNot(contains(keyPrefix)));
      }
    });
  });

  group('2. SHA-256 & Binary/Dataset Anti-Drift Verification', () {
    test(
      'FastText .ftq & _meta.json match artifacts/ copies and documented SHA-256 hashes',
      () {
        final pairs = <({String asset, String artifact, String cardText, bool isFtq})>[
          (
            asset: 'assets/models/vn_financial_fasttext_v1.ftq',
            artifact:
                'tools/financial_ai/artifacts/vn_financial_fasttext_v1.ftq',
            cardText: finCardText,
            isFtq: true,
          ),
          (
            asset: 'assets/models/vn_financial_fasttext_v1_meta.json',
            artifact:
                'tools/financial_ai/artifacts/vn_financial_fasttext_v1_meta.json',
            cardText: finCardText,
            isFtq: false,
          ),
          (
            asset: 'assets/models/vn_money_split_fasttext_v1.ftq',
            artifact:
                'tools/financial_ai/artifacts/vn_money_split_fasttext_v1.ftq',
            cardText: splitCardText,
            isFtq: true,
          ),
          (
            asset: 'assets/models/vn_money_split_fasttext_v1_meta.json',
            artifact:
                'tools/financial_ai/artifacts/vn_money_split_fasttext_v1_meta.json',
            cardText: splitCardText,
            isFtq: false,
          ),
        ];

        for (final p in pairs) {
          final assetFile = File(p.asset);
          final artifactFile = File(p.artifact);
          expect(assetFile.existsSync(), isTrue, reason: 'Missing ${p.asset}');
          expect(
            artifactFile.existsSync(),
            isTrue,
            reason: 'Missing ${p.artifact}',
          );

          final assetHash = _sha256File(assetFile);
          final artifactHash = _sha256File(artifactFile);
          final assetSize = assetFile.lengthSync();
          expect(
            assetHash,
            equals(artifactHash),
            reason: 'Drift between ${p.asset} and ${p.artifact}',
          );
          expect(
            assetSize,
            equals(artifactFile.lengthSync()),
            reason: 'Size drift between ${p.asset} and ${p.artifact}',
          );
          expect(
            p.cardText,
            contains(assetHash),
            reason: 'Model Card missing live SHA-256 of ${p.asset}',
          );
          expect(
            p.cardText,
            contains('$assetSize'),
            reason: 'Model Card missing live byte size of ${p.asset}',
          );
          expect(
            evalReportDocText,
            contains(assetHash),
            reason: 'AI_EVALUATION_REPORT missing SHA-256 of ${p.asset}',
          );
          expect(
            evalReportDocText,
            contains('$assetSize'),
            reason: 'AI_EVALUATION_REPORT missing byte size of ${p.asset}',
          );

          if (p.isFtq) {
            final metaFile = File(p.asset.replaceFirst('.ftq', '_meta.json'));
            final meta =
                jsonDecode(metaFile.readAsStringSync()) as Map<String, dynamic>;
            expect(meta['sha256'], assetHash);
            expect(meta['sizeBytes'], assetSize);

            final parsed = FastTextBinaryModel.parseAndVerify(
              assetFile.readAsBytesSync(),
              expectedSha256: assetHash,
            );
            expect(parsed.hasExplicitOodClass, isTrue);
            expect(parsed.numClasses, meta['numClasses']);
            expect(parsed.totalClasses, meta['totalOutputClasses']);
          }
        }
      },
    );

    test(
      'all dataset JSONL files match exact SHA-256 hashes documented in Model Cards',
      () {
        final datasetExpectations = <({String path, String docText})>[
          (
            path: 'tools/financial_ai/datasets/train.jsonl',
            docText: finCardText,
          ),
          (path: 'tools/financial_ai/datasets/val.jsonl', docText: finCardText),
          (
            path: 'tools/financial_ai/datasets/test.jsonl',
            docText: finCardText,
          ),
          (
            path: 'tools/financial_ai/datasets/hard_v2_test.jsonl',
            docText: finCardText,
          ),
          (
            path: 'tools/financial_ai/datasets/ood_financial_train.jsonl',
            docText: finCardText,
          ),
          (
            path: 'tools/financial_ai/datasets/ood_financial_val.jsonl',
            docText: finCardText,
          ),
          (
            path: 'tools/financial_ai/datasets/ood_financial_test.jsonl',
            docText: finCardText,
          ),
          (
            path: 'tools/financial_ai/datasets/money_split_train.jsonl',
            docText: splitCardText,
          ),
          (
            path: 'tools/financial_ai/datasets/money_split_val.jsonl',
            docText: splitCardText,
          ),
          (
            path: 'tools/financial_ai/datasets/money_split_test.jsonl',
            docText: splitCardText,
          ),
          (
            path: 'tools/financial_ai/datasets/ood_money_split_train.jsonl',
            docText: splitCardText,
          ),
          (
            path: 'tools/financial_ai/datasets/ood_money_split_val.jsonl',
            docText: splitCardText,
          ),
          (
            path: 'tools/financial_ai/datasets/ood_money_split_test.jsonl',
            docText: splitCardText,
          ),
        ];

        for (final item in datasetExpectations) {
          final file = File(item.path);
          expect(file.existsSync(), isTrue, reason: 'Missing ${item.path}');
          final hash = _sha256File(file);
          final size = file.lengthSync();
          expect(
            item.docText,
            contains(hash),
            reason: 'Model Card missing SHA-256 of ${item.path}',
          );
          expect(
            item.docText,
            contains('$size'),
            reason: 'Model Card missing byte size of ${item.path}',
          );
        }
      },
    );
  });

  group('3. ASR Placeholder Truthfulness & Owner Approval Gate', () {
    test(
      'every ASR/VAD model file < 1 MB in assets/models/ is explicitly documented as placeholder',
      () {
        final modelsDir = Directory('assets/models');
        expect(modelsDir.existsSync(), isTrue);

        final smallNonFastTextFiles =
            modelsDir.listSync().whereType<File>().where((f) {
              final name = f.uri.pathSegments.last;
              return !name.endsWith('.ftq') &&
                  !name.endsWith('.json') &&
                  f.lengthSync() < 1024 * 1024;
            }).toList()..sort((a, b) => a.path.compareTo(b.path));

        expect(smallNonFastTextFiles.length, equals(4));

        for (final file in smallNonFastTextFiles) {
          final fileName = file.uri.pathSegments.last;
          final sizeBytes = file.lengthSync();
          final hash = _sha256File(file);

          expect(sizeBytes, lessThan(20 * 1024));
          expect(
            asrAdrText,
            contains(fileName),
            reason: 'ASR ADR missing placeholder filename $fileName',
          );
          expect(
            asrAdrText,
            contains('$sizeBytes'),
            reason: 'ASR ADR missing placeholder size $sizeBytes for $fileName',
          );
          expect(
            asrAdrText,
            contains(hash),
            reason: 'ASR ADR missing placeholder SHA-256 for $fileName',
          );
          expect(
            evalReportDocText,
            contains(hash),
            reason:
                'AI_EVALUATION_REPORT missing placeholder hash for $fileName',
          );
        }

        // Cross-check LocalAsrModelCatalog defaults never claim runtime readiness
        expect(LocalAsrModelCatalog.defaults.length, equals(4));
        for (final spec in LocalAsrModelCatalog.defaults) {
          expect(spec.runtimeIntegrated, isFalse, reason: spec.id);
          expect(spec.verifiedInferenceCapable, isFalse, reason: spec.id);
          expect(spec.bundledAssetPath, isNotNull, reason: spec.id);

          final bundled = File(spec.bundledAssetPath!);
          expect(bundled.existsSync(), isTrue, reason: spec.bundledAssetPath);
          expect(bundled.lengthSync(), equals(spec.sizeBytes), reason: spec.id);
          expect(_sha256File(bundled), equals(spec.sha256Hex), reason: spec.id);
        }

        // Non-commercial NC-ND model remains license-blocked
        expect(
          LocalAsrModelCatalog.sherpaZipformerViNc.commercialAllowed,
          isFalse,
        );

        // Owner approval must still be unsigned (empty) for ASR engine
        final approvals =
            jsonDecode(
                  File(
                    'docs/upgrade_v2/state/owner_approvals.json',
                  ).readAsStringSync(),
                )
                as Map<String, dynamic>;
        expect(approvals['approved_asr_engine'], equals(''));
      },
    );
  });

  group('4. Evaluation Regression Gates & Live Anti-Leakage Verification', () {
    test(
      'JSON evaluation artifacts meet baseline thresholds and match Model Card figures',
      () {
        final finEval =
            jsonDecode(
                  File(
                    'tools/financial_ai/artifacts/eval_report.json',
                  ).readAsStringSync(),
                )
                as Map<String, dynamic>;
        final splitEval =
            jsonDecode(
                  File(
                    'tools/financial_ai/artifacts/vn_money_split_fasttext_v1_eval.json',
                  ).readAsStringSync(),
                )
                as Map<String, dynamic>;
        final fullEval =
            jsonDecode(
                  File(
                    'tools/financial_ai/artifacts/v327_full_ai_eval_report.json',
                  ).readAsStringSync(),
                )
                as Map<String, dynamic>;

        // Financial AI thresholds
        expect(
          (finEval['test_samples'] as num).toInt(),
          greaterThanOrEqualTo(1200),
        );
        expect(
          (finEval['ood_test_samples'] as num).toInt(),
          greaterThanOrEqualTo(300),
        );
        expect(
          (finEval['accuracy'] as num).toDouble(),
          greaterThanOrEqualTo(0.99),
        );
        expect(
          (finEval['macro_f1'] as num).toDouble(),
          greaterThanOrEqualTo(0.99),
        );
        expect(
          (finEval['ood_unknown_rejection_rate'] as num).toDouble(),
          greaterThanOrEqualTo(0.98),
        );
        expect(
          (finEval['ood_auroc'] as num).toDouble(),
          greaterThanOrEqualTo(0.99),
        );
        expect(
          (finEval['false_auto_assignment_rate'] as num).toDouble(),
          lessThanOrEqualTo(0.005),
        );
        expect((finEval['ece'] as num).toDouble(), lessThanOrEqualTo(0.05));
        expect(
          (finEval['id_false_auto_assignments'] as num).toInt(),
          equals(0),
        );

        // Money Split AI thresholds
        expect(
          (splitEval['heldOutTestSamples'] as num).toInt(),
          greaterThanOrEqualTo(200),
        );
        expect(
          (splitEval['heldOutOodTestSamples'] as num).toInt(),
          greaterThanOrEqualTo(400),
        );
        expect(
          (splitEval['testAccuracy'] as num).toDouble(),
          greaterThanOrEqualTo(0.99),
        );
        expect(
          (splitEval['testMacroF1'] as num).toDouble(),
          greaterThanOrEqualTo(0.99),
        );
        expect(
          (splitEval['oodUnknownRejectionRate'] as num).toDouble(),
          greaterThanOrEqualTo(0.99),
        );
        expect(
          (splitEval['oodAuroc'] as num).toDouble(),
          greaterThanOrEqualTo(0.99),
        );
        expect(
          (splitEval['falseAutoAssignmentRate'] as num).toDouble(),
          lessThanOrEqualTo(0.005),
        );
        expect(
          (splitEval['expectedCalibrationError'] as num).toDouble(),
          lessThanOrEqualTo(0.05),
        );

        // Full report leakage audit
        final leakage = fullEval['leakageAudit'] as Map<String, dynamic>;
        expect(leakage['financialIdLeakagePct'], equals(0.0));
        expect(leakage['financialOodLeakagePct'], equals(0.0));
        expect(leakage['financialOodVsIdLeakagePct'], equals(0.0));
        expect(leakage['moneySplitIdLeakagePct'], equals(0.0));
        expect(leakage['moneySplitOodLeakagePct'], equals(0.0));
        expect(leakage['moneySplitOodVsIdLeakagePct'], equals(0.0));

        // Verify documented numbers match JSON artifacts verbatim (prevents stale docs)
        for (final key in const <String>[
          'accuracy',
          'macro_f1',
          'ood_unknown_rejection_rate',
          'ood_auroc',
          'ece',
        ]) {
          final valStr = finEval[key].toString();
          expect(
            finCardText,
            contains(valStr),
            reason: 'Fin card missing $key',
          );
          expect(
            evalReportDocText,
            contains(valStr),
            reason: 'Eval report missing Fin $key',
          );
        }
        for (final key in const <String>[
          'testAccuracy',
          'testMacroF1',
          'oodUnknownRejectionRate',
          'oodAuroc',
          'expectedCalibrationError',
        ]) {
          final valStr = splitEval[key].toString();
          expect(
            splitCardText,
            contains(valStr),
            reason: 'Split card missing $key',
          );
          expect(
            evalReportDocText,
            contains(valStr),
            reason: 'Eval report missing Split $key',
          );
        }

        // Verify honest disclosure of hard_v2 near-dup audit finding
        expect(finCardText, contains('hard_v2=55'));
        expect(evalReportDocText, contains('hard_v2=55'));
      },
    );

    test(
      'live JSONL anti-leakage audit confirms 0 exact normalized text & template_id overlap across all splits',
      () {
        final finTr = _readJsonlRows('tools/financial_ai/datasets/train.jsonl');
        final finVa = _readJsonlRows('tools/financial_ai/datasets/val.jsonl');
        final finTe = _readJsonlRows('tools/financial_ai/datasets/test.jsonl');
        final hardV2 = _readJsonlRows(
          'tools/financial_ai/datasets/hard_v2_test.jsonl',
        );
        final hardV2Id = hardV2
            .where((r) => r['label'] != '__ood__')
            .toList(growable: false);
        final hardV2Ood = hardV2
            .where((r) => r['label'] == '__ood__')
            .toList(growable: false);

        final oodTr = _readJsonlRows(
          'tools/financial_ai/datasets/ood_financial_train.jsonl',
        );
        final oodVa = _readJsonlRows(
          'tools/financial_ai/datasets/ood_financial_val.jsonl',
        );
        final oodTe = _readJsonlRows(
          'tools/financial_ai/datasets/ood_financial_test.jsonl',
        );

        final finTrNorm = _normalizedTextSet(finTr);
        final finVaNorm = _normalizedTextSet(finVa);
        final finTeNorm = _normalizedTextSet(finTe);
        final hardNorm = _normalizedTextSet(hardV2);
        final hardIdNorm = _normalizedTextSet(hardV2Id);
        final hardOodNorm = _normalizedTextSet(hardV2Ood);

        final oodTrNorm = _normalizedTextSet(oodTr);
        final oodVaNorm = _normalizedTextSet(oodVa);
        final oodTeNorm = _normalizedTextSet(oodTe);

        expect(finTrNorm.intersection(finVaNorm), isEmpty);
        expect(finTrNorm.intersection(finTeNorm), isEmpty);
        expect(finVaNorm.intersection(finTeNorm), isEmpty);
        expect(finTrNorm.intersection(hardNorm), isEmpty);
        expect(finVaNorm.intersection(hardNorm), isEmpty);

        expect(oodTrNorm.intersection(oodVaNorm), isEmpty);
        expect(oodTrNorm.intersection(oodTeNorm), isEmpty);
        expect(oodVaNorm.intersection(oodTeNorm), isEmpty);
        expect(oodTrNorm.intersection(hardNorm), isEmpty);
        expect(oodVaNorm.intersection(hardNorm), isEmpty);

        final allFinId = <String>{
          ...finTrNorm,
          ...finVaNorm,
          ...finTeNorm,
          ...hardIdNorm,
        };
        final allFinOod = <String>{
          ...oodTrNorm,
          ...oodVaNorm,
          ...oodTeNorm,
          ...hardOodNorm,
        };
        expect(allFinId.intersection(allFinOod), isEmpty);

        // Template ID disjointness across train / val / test
        final finTrTpl = _templateIdSet(finTr);
        final finVaTpl = _templateIdSet(finVa);
        final finTeTpl = _templateIdSet(finTe);
        expect(finTrTpl.intersection(finVaTpl), isEmpty);
        expect(finTrTpl.intersection(finTeTpl), isEmpty);
        expect(finVaTpl.intersection(finTeTpl), isEmpty);

        final oodTrTpl = _templateIdSet(oodTr);
        final oodVaTpl = _templateIdSet(oodVa);
        final oodTeTpl = _templateIdSet(oodTe);
        expect(oodTrTpl.intersection(oodVaTpl), isEmpty);
        expect(oodTrTpl.intersection(oodTeTpl), isEmpty);
        expect(oodVaTpl.intersection(oodTeTpl), isEmpty);

        // Money Split ID & OOD exact anti-leakage checks
        final msTr = _readJsonlRows(
          'tools/financial_ai/datasets/money_split_train.jsonl',
        );
        final msVa = _readJsonlRows(
          'tools/financial_ai/datasets/money_split_val.jsonl',
        );
        final msTe = _readJsonlRows(
          'tools/financial_ai/datasets/money_split_test.jsonl',
        );
        final msOodTr = _readJsonlRows(
          'tools/financial_ai/datasets/ood_money_split_train.jsonl',
        );
        final msOodVa = _readJsonlRows(
          'tools/financial_ai/datasets/ood_money_split_val.jsonl',
        );
        final msOodTe = _readJsonlRows(
          'tools/financial_ai/datasets/ood_money_split_test.jsonl',
        );

        final msTrNorm = _normalizedTextSet(msTr);
        final msVaNorm = _normalizedTextSet(msVa);
        final msTeNorm = _normalizedTextSet(msTe);
        final msOodTrNorm = _normalizedTextSet(msOodTr);
        final msOodVaNorm = _normalizedTextSet(msOodVa);
        final msOodTeNorm = _normalizedTextSet(msOodTe);

        expect(msTrNorm.intersection(msVaNorm), isEmpty);
        expect(msTrNorm.intersection(msTeNorm), isEmpty);
        expect(msVaNorm.intersection(msTeNorm), isEmpty);
        expect(msOodTrNorm.intersection(msOodVaNorm), isEmpty);
        expect(msOodTrNorm.intersection(msOodTeNorm), isEmpty);
        expect(msOodVaNorm.intersection(msOodTeNorm), isEmpty);

        final allMsId = <String>{...msTrNorm, ...msVaNorm, ...msTeNorm};
        final allMsOod = <String>{
          ...msOodTrNorm,
          ...msOodVaNorm,
          ...msOodTeNorm,
        };
        expect(allMsId.intersection(allMsOod), isEmpty);
      },
    );
  });

  group('5. Deterministic Action Boundary & Cloud Privacy Guardrails', () {
    test('VND Hamilton apportionment conserves exact integer total', () {
      const totalPrimeBill = 1000001;
      final equal3 = SmartMoneySplitAiEngine.apportionExactVnd(
        totalPrimeBill,
        const <double>[1.0, 1.0, 1.0],
      );
      expect(equal3.fold<int>(0, (a, b) => a + b), equals(totalPrimeBill));
      expect(equal3, equals(const <int>[333334, 333334, 333333]));

      const hugeBill = 5000000003;
      final ratioSplit = SmartMoneySplitAiEngine.apportionExactVnd(
        hugeBill,
        const <double>[2.0, 1.0, 1.0],
      );
      expect(ratioSplit.fold<int>(0, (a, b) => a + b), equals(hugeBill));
    });

    test(
      'ClauseSafetyScreener & ConfidencePolicyEngine enforce no-auto-write on unsafe inputs',
      () {
        for (final unsafeText in const <String>[
          'đừng ghi khoản ăn trưa 50k',
          'tôi định mua xe 30 triệu',
          'có nên mua điện thoại 15tr không?',
          'còn 2 triệu trong tài khoản',
          'hủy giao dịch 100k vừa nhập',
        ]) {
          final safety = ClauseSafetyScreener.screenClause(unsafeText);
          expect(
            safety.isBlocked,
            isTrue,
            reason: 'Expected ClauseSafetyScreener to block "$unsafeText"',
          );
        }

        const dummyEntity = ExtractedFinancialEntity(
          rawSegment: 'bảo trì 50k',
          normalizedSegment: 'bảo trì 50k',
          classifierInput: 'bảo trì',
          amountMinor: 50000,
          transactionType: FinancialTransactionType.expense,
          description: 'Bảo trì',
          amountConfidence: 0.95,
          typeConfidence: 0.95,
          merchantConfidence: 0.80,
        );
        final oodPolicy = ConfidencePolicyEngine.evaluate(
          extracted: dummyEntity,
          topPrediction: const CategoryPrediction(
            semanticKey: CategoryPrediction.oodSemanticKey,
            suggestedDisplayName: 'Ngoài phạm vi',
            probability: 0.91,
            origin: ClassifierInferenceOrigin.fastTextIsolateInt8,
          ),
          source: FinancialInputSource.manualText,
          modelMeta: const FinancialModelMetadata(
            modelId: 'vn_financial_fasttext_v1',
            modelVersion: '3.0.0',
            architecture: 'FastText INT8 LFTQ v1',
            sizeBytes: 1007991,
            sha256:
                '10aac86ae5fcb5459ec9946ebbad2c7c8590a98c0ef15e95129a6ab8bff19128',
            numClasses: 30,
            totalOutputClasses: 31,
          ),
          hasValidSourceWallet: true,
          hasValidDestinationWalletIfTransfer: true,
          hasResolvedUserCategory: false,
          isDuplicateCandidate: false,
          allFlags: const <AmbiguityFlag>[],
          oodProbability: 0.91,
        );
        expect(oodPolicy.tier, ConfidenceTier.unknown);
        expect(oodPolicy.canAutoPostUnderPolicy, isFalse);
      },
    );

    test(
      'Gemini cloud defaults to disabled and GeminiPrivacySanitizer scrubs PII',
      () {
        const defaultCfg = GeminiConnectionConfig();
        expect(defaultCfg.enabled, isFalse);
        expect(defaultCfg.hasApiKey, isFalse);
        expect(defaultCfg.maskSensitiveInfo, isTrue);
        expect(defaultCfg.isReadyForCloud, isFalse);

        const raw =
            'Chuyển 250k cho 0912345678 email test@lifeos.vn CCCD 079200012345 BHYT DN4790123456789 mã FAM-9K2P8Q STK 19036888999012 OTP 482910';
        final sanitized = GeminiPrivacySanitizer.sanitize(raw);
        expect(sanitized, contains('250k'));
        expect(sanitized, contains('[ẨN_SĐT]'));
        expect(sanitized, contains('[ẨN_EMAIL]'));
        expect(sanitized, contains('[ẨN_CCCD]'));
        expect(sanitized, contains('[ẨN_BHYT]'));
        expect(sanitized, contains('[ẨN_MÃ_NHÓM]'));
        expect(sanitized, contains('[ẨN_SỐ_TK]'));
        expect(sanitized, isNot(contains('0912345678')));
        expect(sanitized, isNot(contains('test@lifeos.vn')));
        expect(sanitized, isNot(contains('079200012345')));
        expect(sanitized, isNot(contains('19036888999012')));
        expect(sanitized, isNot(contains('482910')));
      },
    );
  });
}
