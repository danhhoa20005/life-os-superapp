import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../support/lifeos_synthetic_fixture_factory.dart';

void main() {
  group('W0 Architecture, CI & Synthetic Fixture Guards (X01.01, X11.01-02, X12.01)', () {
    test(
      'X01.01: Clean Architecture domain boundary has zero Flutter/Firebase/MethodChannel imports across all 18 modules',
      () {
        final featuresRoot = Directory('lib/features');
        expect(featuresRoot.existsSync(), isTrue);

        final featureDirs = featuresRoot
            .listSync()
            .whereType<Directory>()
            .map((d) => d.uri.pathSegments.where((s) => s.isNotEmpty).last)
            .toSet();

        const expected18Modules = <String>{
          'app_update',
          'authentication',
          'automation',
          'backup',
          'budgets',
          'calendar',
          'daily_life',
          'dashboard',
          'documents',
          'family',
          'financial_ai',
          'motion_gallery',
          'notifications',
          'pro_utilities',
          'tasks',
          'transactions',
          'vehicles',
          'voice_assistant',
        };
        expect(featureDirs, containsAll(expected18Modules));

        final forbidden = <String>[
          'cloud_firestore',
          'firebase_',
          'package:flutter/material',
          'package:flutter/widgets',
          'package:flutter/cupertino',
          'package:flutter/services',
          'MethodChannel',
        ];

        final violations = <String>[];
        var domainFileCount = 0;

        for (final entity in featuresRoot.listSync(recursive: true)) {
          if (entity is! File || !entity.path.endsWith('.dart')) continue;
          final norm = entity.path.replaceAll('\\', '/');
          if (!norm.contains('/domain/')) continue;
          domainFileCount++;
          final lines = entity.readAsLinesSync();
          for (var i = 0; i < lines.length; i++) {
            final trimmed = lines[i].trim();
            if (!trimmed.startsWith('import ')) continue;
            for (final bad in forbidden) {
              if (trimmed.contains(bad)) {
                violations.add('$norm:${i + 1}: $trimmed');
              }
            }
          }
        }

        expect(domainFileCount, greaterThanOrEqualTo(70));
        expect(
          violations,
          isEmpty,
          reason:
              'Domain layer must stay pure Dart without UI/Firebase/Native imports.',
        );
      },
    );

    test(
      'X01.01: Global LifeOS invariants (0 Cubit, 0 context.watch, 0 showSnackBar, 41 unique routes)',
      () {
        final libDir = Directory('lib');
        final cubitHits = <String>[];
        final watchHits = <String>[];
        final snackbarHits = <String>[];

        for (final entity in libDir.listSync(recursive: true)) {
          if (entity is! File || !entity.path.endsWith('.dart')) continue;
          final content = entity.readAsStringSync();
          if (content.contains('extends Cubit')) cubitHits.add(entity.path);
          if (content.contains('context.watch')) watchHits.add(entity.path);
          if (content.contains('.showSnackBar(')) snackbarHits.add(entity.path);
        }

        expect(cubitHits, isEmpty);
        expect(watchHits, isEmpty);
        expect(snackbarHits, isEmpty);

        final routerSource = File('lib/app/app_router.dart').readAsStringSync();
        final routes = RegExp(
          r"path:\s*'([^']+)'",
        ).allMatches(routerSource).map((m) => m.group(1)!).toList();
        expect(routes.length, greaterThanOrEqualTo(41));
        expect(
          routes.toSet().length,
          routes.length,
          reason: 'Duplicate GoRoute path detected in app_router.dart',
        );
      },
    );

    test(
      'X11.02: Synthetic fixture factory is deterministic, PII-free, and satisfies independent integer VND invariants',
      () {
        final id = LifeOsSyntheticFixtureFactory.buildIdentityPack();
        expect(id.emailA, endsWith('@example.test'));
        expect(id.emailB, endsWith('@example.test'));
        expect(id.uidA, isNot(equals(id.uidB)));

        final seqA = LifeOsSyntheticFixtureFactory.buildLedgerSequence(
          seed: 20261127,
          operationCount: 500,
        );
        final seqB = LifeOsSyntheticFixtureFactory.buildLedgerSequence(
          seed: 20261127,
          operationCount: 500,
        );

        expect(seqA.expectedBalancesMinor, equals(seqB.expectedBalancesMinor));
        expect(seqA.operations.length, 500);

        final openSum = seqA.openingBalancesMinor.values.fold<int>(
          0,
          (a, b) => a + b,
        );
        final closeSum = seqA.expectedBalancesMinor.values.fold<int>(
          0,
          (a, b) => a + b,
        );
        expect(
          closeSum,
          equals(
            openSum +
                seqA.expectedTotalIncomeMinor -
                seqA.expectedTotalExpenseMinor,
          ),
        );

        final dates = LifeOsSyntheticFixtureFactory.buildBoundaryDatesUtc();
        expect(dates.any((d) => d.month == 2 && d.day == 29), isTrue);

        final corpus = LifeOsSyntheticFixtureFactory.buildVietnameseAiCorpus();
        expect(corpus.where((u) => u.requiresClarification).length, 2);
      },
    );

    test(
      'X12.01: CI pipeline enforces strict format, analyze, Flutter test, Functions, Emulator, Gradle dual-flavor & fail-closed signing',
      () {
        final ci = File('.github/workflows/ci.yml').readAsStringSync();
        expect(ci, contains('dart format --output=none --set-exit-if-changed'));
        expect(ci, contains('flutter analyze --fatal-infos --fatal-warnings'));
        expect(ci, contains('flutter test --coverage'));
        expect(ci, contains(':app:testPlayDebugUnitTest'));
        expect(ci, contains(':app:testGithubDebugUnitTest'));
        expect(ci, contains('firebase emulators:exec --only auth,firestore'));
        expect(ci, contains("LIFEOS_REQUIRE_RELEASE_SIGNING: 'true'"));
        expect(ci, contains("LIFEOS_ALLOW_DEBUG_SIGNED_RELEASE: 'false'"));
      },
    );
  });
}
