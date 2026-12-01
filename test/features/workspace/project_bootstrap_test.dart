import 'dart:async';

import 'package:firebridge_flutter/firebridge_flutter.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inai/features/workspace/project_bootstrap.dart';

void main() {
  group('inaiProjectIdForEmail', () {
    test('uses the account local part and INAI suffix', () {
      expect(
        inaiProjectIdForEmail('tharanitharan305@gmail.com'),
        'tharanitharan305-inai-base',
      );
    });

    test('normalizes invalid characters and keeps the ID within 30 chars', () {
      final projectId = inaiProjectIdForEmail(
        '9John.Doe+tag.with-a-very-long-localpart@gmail.com',
      );

      expect(projectId, startsWith('u-9john-doe-tag'));
      expect(projectId, endsWith('-inai-base'));
      expect(projectId.length, lessThanOrEqualTo(30));
      expect(projectId, matches(RegExp(r'^[a-z][a-z0-9-]{4,28}[a-z0-9]$')));
    });

    test('rejects an account without a local part and domain separator', () {
      expect(
        () => inaiProjectIdForEmail('not-an-email'),
        throwsA(isA<FormatException>()),
      );
    });

    test('creates a stable unique fallback project ID within the limit', () {
      final first = inaiFallbackProjectId(
        'tharanitharan305-inai-base',
        '109674290261008177794',
      );
      final sameAccount = inaiFallbackProjectId(
        'tharanitharan305-inai-base',
        '109674290261008177794',
      );
      final otherAccount = inaiFallbackProjectId(
        'tharanitharan305-inai-base',
        'another-google-account',
      );

      expect(first, sameAccount);
      expect(first, isNot(otherAccount));
      expect(first, endsWith('-inai-base-08177794'));
      expect(first.length, lessThanOrEqualTo(30));
      expect(first, matches(RegExp(r'^[a-z][a-z0-9-]*[a-z0-9]$')));
    });
  });

  group('FirebridgeInaiProjectRepository', () {
    const projectId = 'tharanitharan305-inai-base';

    test(
      'reuses the exact matching project without creating another',
      () async {
        const existing = FirebridgeProject(
          projectId: projectId,
          projectNumber: '123',
          name: projectId,
          isFirebaseEnabled: true,
        );
        final service = _FakeProjectService(projects: [existing]);
        final repository = FirebridgeInaiProjectRepository(
          projectService: service,
        );

        final result = await repository.findOrCreateProject(
          projectId,
          onProgress: (_) {},
        );

        expect(result.projectId, existing.projectId);
        expect(result.isReady, isTrue);
        expect(service.createCalls, 0);
        expect(service.inspectCalls, 1);
        expect(service.anonymousSignInCalls, 0);
      },
    );

    test('updates selected project readiness after preparation', () async {
      const existing = FirebridgeProject(
        projectId: projectId,
        projectNumber: '123',
        name: projectId,
      );
      final repository = FirebridgeInaiProjectRepository(
        projectService: _FakeProjectService(projects: [existing]),
      );
      final viewModel = ProjectBootstrapViewModel(repository: repository);
      await viewModel.resolveForEmail('tharanitharan305@gmail.com');

      final prepared = existing.copyWith(
        isFirebaseEnabled: true,
        isFirestoreActive: true,
      );
      viewModel.updateProject(prepared);

      expect(viewModel.project?.isReady, isTrue);
      expect(viewModel.project?.projectNumber, '123');
      viewModel.dispose();
    });

    test('creates the named project without enabling Firebase Auth', () async {
      final service = _FakeProjectService(projects: const []);
      final repository = FirebridgeInaiProjectRepository(
        projectService: service,
      );

      final result = await repository.findOrCreateProject(
        projectId,
        onProgress: (_) {},
      );

      expect(result.projectId, projectId);
      expect(service.createCalls, 1);
      expect(service.createdProjectId, projectId);
      expect(service.createdName, projectId);
      expect(service.anonymousSignInCalls, 0);
    });

    test(
      'prefers the account fallback project when it already exists',
      () async {
        const base = FirebridgeProject(
          projectId: projectId,
          projectNumber: '123',
          name: projectId,
          isFirebaseEnabled: true,
        );
        const fallback = FirebridgeProject(
          projectId: 'tharanithar-inai-base-01008177',
          projectNumber: '456',
          name: 'INAI private cloud',
          isFirebaseEnabled: true,
        );
        final service = _FakeProjectService(projects: [base, fallback]);
        final repository = FirebridgeInaiProjectRepository(
          projectService: service,
        );

        final result = await repository.findOrCreateProject(
          projectId,
          preferredProjectId: fallback.projectId,
          onProgress: (_) {},
        );

        expect(result.projectId, fallback.projectId);
        expect(result.isReady, isTrue);
        expect(service.createCalls, 0);
      },
    );

    test('creates a unique fallback project when requested', () async {
      const fallbackProjectId = 'tharanithar-inai-base-01008177';
      final service = _FakeProjectService(projects: const []);
      final repository = FirebridgeInaiProjectRepository(
        projectService: service,
      );

      final result = await repository.createFallbackProject(
        fallbackProjectId,
        onProgress: (_) {},
      );

      expect(result.projectId, fallbackProjectId);
      expect(service.createdProjectId, fallbackProjectId);
      expect(service.createCalls, 1);
      expect(service.anonymousSignInCalls, 0);
    });
  });

  test('reset ignores a project lookup that finishes after sign-out', () async {
    const project = FirebridgeProject(
      projectId: 'tharanitharan305-inai-base',
      projectNumber: '123',
      name: 'INAI',
    );
    final repository = _DelayedProjectRepository();
    final viewModel = ProjectBootstrapViewModel(repository: repository);
    final lookup = viewModel.resolveForEmail('tharanitharan305@gmail.com');

    viewModel.reset();
    repository.result.complete(project);
    await lookup;

    expect(viewModel.project, isNull);
    expect(viewModel.projectId, isNull);
    expect(viewModel.isRunning, isFalse);
    viewModel.dispose();
  });
}

class _DelayedProjectRepository implements InaiProjectRepository {
  final result = Completer<FirebridgeProject>();

  @override
  Future<FirebridgeProject> findOrCreateProject(
    String projectId, {
    String? preferredProjectId,
    required void Function(String message) onProgress,
  }) => result.future;

  @override
  Future<FirebridgeProject> createFallbackProject(
    String projectId, {
    required void Function(String message) onProgress,
  }) => result.future;
}

class _FakeProjectService implements FirebridgeProjectService {
  _FakeProjectService({required this.projects});

  final List<FirebridgeProject> projects;
  int createCalls = 0;
  int inspectCalls = 0;
  int anonymousSignInCalls = 0;
  String? createdProjectId;
  String? createdName;

  @override
  Future<List<FirebridgeProject>> list() async => projects;

  @override
  Future<FirebridgeProject> create({
    required String name,
    String? projectId,
    String location = 'nam5',
    void Function(String step, String message)? onProgress,
  }) async {
    createCalls++;
    createdName = name;
    createdProjectId = projectId;
    return FirebridgeProject(
      projectId: projectId!,
      projectNumber: '',
      name: name,
      isFirebaseEnabled: true,
      isFirestoreActive: true,
    );
  }

  @override
  Future<FirebridgeProject> prepareExistingProject({
    required String projectId,
    String location = 'nam5',
    void Function(String step, String message)? onProgress,
  }) async {
    return FirebridgeProject(
      projectId: projectId,
      projectNumber: '',
      name: projectId,
      isFirebaseEnabled: true,
      isFirestoreActive: true,
    );
  }

  @override
  Future<void> initializeAuth(String projectId) async {}

  @override
  Future<void> enableAnonymousSignIn(String projectId) async {
    anonymousSignInCalls++;
  }

  @override
  Future<void> deployFirestoreRules(
    String projectId, {
    required String source,
    String databaseId = '(default)',
    List<String> replaceableSources = const [],
  }) async {}

  @override
  Future<FirebridgeProject> inspect(String projectId) async {
    inspectCalls++;
    final project = projects.firstWhere(
      (project) => project.projectId == projectId,
    );
    return project.copyWith(
      isFirebaseEnabled: true,
      isFirestoreActive: true,
      firestoreState: 'READY',
    );
  }
}
