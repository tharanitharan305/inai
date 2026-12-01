import 'package:firebridge_flutter/firebridge_flutter.dart';
import 'package:flutter/foundation.dart';

import '../connection/inai_chat_rules.dart';

abstract interface class CloudProbeRepository {
  Future<FirebridgeProject> prepareProject(
    String projectId, {
    required void Function(String message) onProgress,
  });
  Future<void> verifyOwnedProject(String projectId);
  Future<String> addTestDocument(String projectId);
}

class FirebridgeCloudProbeRepository implements CloudProbeRepository {
  @override
  Future<FirebridgeProject> prepareProject(
    String projectId, {
    required void Function(String message) onProgress,
  }) async {
    final project = await Firebridge.projects.prepareExistingProject(
      projectId: projectId,
      location: Firebridge.config.defaultRegion,
      onProgress: (_, message) => onProgress(message),
    );
    onProgress('Installing INAI chat security rules…');
    await Firebridge.projects.deployFirestoreRules(
      projectId,
      source: inaiChatFirestoreRules,
      replaceableSources: [inaiLegacyChatFirestoreRules],
    );
    return project;
  }

  @override
  Future<void> verifyOwnedProject(String projectId) async {
    final collection = Firebridge.use(
      projectId,
    ).firestore.collection('_inai_poc_checks');
    final probeId = 'inai_poc_${DateTime.now().toUtc().microsecondsSinceEpoch}';

    final created = await collection.add({
      'purpose': 'temporary_owner_access_check',
      'probeId': probeId,
      'createdAt': DateTime.now().toUtc(),
    });

    try {
      final readBack = await collection.doc(created.id).get();
      if (readBack == null || readBack['probeId'] != probeId) {
        throw StateError(
          'The temporary Firestore check could not be read back.',
        );
      }
    } finally {
      await collection.doc(created.id).delete();
    }
  }

  @override
  Future<String> addTestDocument(String projectId) async {
    final document = await Firebridge.use(projectId).firestore
        .collection('inai_test_documents')
        .add({
          'purpose': 'manual_firestore_test',
          'message': 'Test document created by INAI.',
          'projectId': projectId,
        });
    return document.id;
  }
}

class CloudProbeViewModel extends ChangeNotifier {
  CloudProbeViewModel({required this.repository, required this.projectId});

  final CloudProbeRepository repository;
  final String projectId;

  bool _isRunning = false;
  bool _isAddingTestDocument = false;
  bool _isPreparingProject = false;
  bool _hasSucceeded = false;
  FirebridgeProject? _preparedProject;
  String? _preparationProgress;
  String? _preparationErrorMessage;
  String? _errorMessage;
  String? _testDocumentId;
  String? _testDocumentErrorMessage;

  bool get isRunning => _isRunning;
  bool get isAddingTestDocument => _isAddingTestDocument;
  bool get isPreparingProject => _isPreparingProject;
  bool get hasSucceeded => _hasSucceeded;
  FirebridgeProject? get preparedProject => _preparedProject;
  String? get preparationProgress => _preparationProgress;
  String? get preparationErrorMessage => _preparationErrorMessage;
  String? get errorMessage => _errorMessage;
  String? get testDocumentId => _testDocumentId;
  String? get testDocumentErrorMessage => _testDocumentErrorMessage;

  Future<FirebridgeProject?> prepareProject() async {
    if (_isRunning || _isAddingTestDocument || _isPreparingProject) return null;

    _isPreparingProject = true;
    _preparedProject = null;
    _preparationProgress = 'Starting project setup…';
    _preparationErrorMessage = null;
    _errorMessage = null;
    notifyListeners();

    try {
      _preparedProject = await repository.prepareProject(
        projectId,
        onProgress: (message) {
          _preparationProgress = message;
          notifyListeners();
        },
      );
      _preparationProgress = 'Project is ready for INAI.';
      return _preparedProject;
    } catch (error) {
      _preparationErrorMessage = 'Project setup failed: $error';
      return null;
    } finally {
      _isPreparingProject = false;
      notifyListeners();
    }
  }

  Future<void> runCheck() async {
    if (_isRunning || _isAddingTestDocument || _isPreparingProject) return;

    _isRunning = true;
    _hasSucceeded = false;
    _errorMessage = null;
    notifyListeners();

    try {
      await repository.verifyOwnedProject(projectId);
      _hasSucceeded = true;
    } catch (error) {
      _errorMessage = 'Cloud check failed: $error';
    } finally {
      _isRunning = false;
      notifyListeners();
    }
  }

  Future<void> addTestDocument() async {
    if (_isRunning || _isAddingTestDocument || _isPreparingProject) return;

    _isAddingTestDocument = true;
    _testDocumentId = null;
    _testDocumentErrorMessage = null;
    notifyListeners();

    try {
      _testDocumentId = await repository.addTestDocument(projectId);
    } catch (error) {
      _testDocumentErrorMessage = 'Could not add test document: $error';
    } finally {
      _isAddingTestDocument = false;
      notifyListeners();
    }
  }
}
