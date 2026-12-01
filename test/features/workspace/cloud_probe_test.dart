import 'package:flutter_test/flutter_test.dart';
import 'package:firebridge_flutter/firebridge_flutter.dart';
import 'package:inai/features/workspace/cloud_probe.dart';

void main() {
  group('CloudProbeViewModel', () {
    test('prepares the selected project and reports progress', () async {
      final repository = _FakeCloudProbeRepository();
      final viewModel = CloudProbeViewModel(
        repository: repository,
        projectId: 'owner-project',
      );

      final result = await viewModel.prepareProject();

      expect(repository.preparedProjectId, 'owner-project');
      expect(result?.isReady, isTrue);
      expect(viewModel.preparedProject, same(repository.preparedProject));
      expect(viewModel.preparationProgress, 'Project is ready for INAI.');
      expect(viewModel.preparationErrorMessage, isNull);
      expect(viewModel.isPreparingProject, isFalse);

      viewModel.dispose();
    });

    test('surfaces project setup failures and allows retry', () async {
      final repository = _FakeCloudProbeRepository(
        preparationError: StateError('permission denied'),
      );
      final viewModel = CloudProbeViewModel(
        repository: repository,
        projectId: 'owner-project',
      );

      final failedResult = await viewModel.prepareProject();

      expect(failedResult, isNull);
      expect(viewModel.preparationErrorMessage, contains('permission denied'));
      expect(viewModel.isPreparingProject, isFalse);

      repository.preparationError = null;
      final successfulResult = await viewModel.prepareProject();

      expect(successfulResult?.isReady, isTrue);
      expect(viewModel.preparationErrorMessage, isNull);
      expect(repository.preparationCalls, 2);

      viewModel.dispose();
    });

    test('reports success after the repository check completes', () async {
      final repository = _FakeCloudProbeRepository();
      final viewModel = CloudProbeViewModel(
        repository: repository,
        projectId: 'owner-project',
      );

      await viewModel.runCheck();

      expect(repository.projectId, 'owner-project');
      expect(viewModel.hasSucceeded, isTrue);
      expect(viewModel.errorMessage, isNull);
      expect(viewModel.isRunning, isFalse);

      viewModel.dispose();
    });

    test('surfaces repository errors and allows a later retry', () async {
      final repository = _FakeCloudProbeRepository(
        error: StateError('permission denied'),
      );
      final viewModel = CloudProbeViewModel(
        repository: repository,
        projectId: 'owner-project',
      );

      await viewModel.runCheck();

      expect(viewModel.hasSucceeded, isFalse);
      expect(viewModel.errorMessage, contains('permission denied'));
      expect(viewModel.isRunning, isFalse);

      repository.error = null;
      await viewModel.runCheck();

      expect(repository.calls, 2);
      expect(viewModel.hasSucceeded, isTrue);
      expect(viewModel.errorMessage, isNull);

      viewModel.dispose();
    });

    test('adds a persistent test document to the selected project', () async {
      final repository = _FakeCloudProbeRepository();
      final viewModel = CloudProbeViewModel(
        repository: repository,
        projectId: 'user-inai-base',
      );

      await viewModel.addTestDocument();

      expect(repository.addedDocumentProjectId, 'user-inai-base');
      expect(viewModel.testDocumentId, 'test-document-id');
      expect(viewModel.testDocumentErrorMessage, isNull);
      expect(viewModel.isAddingTestDocument, isFalse);

      viewModel.dispose();
    });

    test('surfaces test document write errors', () async {
      final repository = _FakeCloudProbeRepository(
        addDocumentError: StateError('permission denied'),
      );
      final viewModel = CloudProbeViewModel(
        repository: repository,
        projectId: 'user-inai-base',
      );

      await viewModel.addTestDocument();

      expect(viewModel.testDocumentId, isNull);
      expect(viewModel.testDocumentErrorMessage, contains('permission denied'));
      expect(viewModel.isAddingTestDocument, isFalse);

      viewModel.dispose();
    });
  });
}

class _FakeCloudProbeRepository implements CloudProbeRepository {
  _FakeCloudProbeRepository({
    this.error,
    this.addDocumentError,
    this.preparationError,
  });

  Object? error;
  Object? addDocumentError;
  Object? preparationError;
  String? projectId;
  String? addedDocumentProjectId;
  String? preparedProjectId;
  int calls = 0;
  int preparationCalls = 0;
  final preparedProject = const FirebridgeProject(
    projectId: 'owner-project',
    projectNumber: '123',
    name: 'Owner project',
    isFirebaseEnabled: true,
    isFirestoreActive: true,
  );

  @override
  Future<FirebridgeProject> prepareProject(
    String projectId, {
    required void Function(String message) onProgress,
  }) async {
    preparationCalls++;
    preparedProjectId = projectId;
    onProgress('Configuring Firebase');
    if (preparationError case final failure?) throw failure;
    return preparedProject;
  }

  @override
  Future<void> verifyOwnedProject(String projectId) async {
    calls++;
    this.projectId = projectId;
    if (error case final failure?) throw failure;
  }

  @override
  Future<String> addTestDocument(String projectId) async {
    addedDocumentProjectId = projectId;
    if (addDocumentError case final failure?) throw failure;
    return 'test-document-id';
  }
}
