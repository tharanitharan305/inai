import 'package:firebridge_flutter/firebridge_flutter.dart';
import 'package:flutter/foundation.dart';

const _projectSuffix = '-inai-base';
const _maxProjectPrefixLength = 30 - _projectSuffix.length;

String inaiProjectIdForEmail(String email) {
  final atIndex = email.indexOf('@');
  if (atIndex <= 0) {
    throw const FormatException('The signed-in account has no valid email.');
  }

  var prefix = email
      .substring(0, atIndex)
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9-]'), '-')
      .replaceAll(RegExp(r'-+'), '-')
      .replaceAll(RegExp(r'^-+|-+$'), '');

  if (prefix.isEmpty) prefix = 'user';
  if (!RegExp(r'^[a-z]').hasMatch(prefix)) prefix = 'u-$prefix';
  if (prefix.length > _maxProjectPrefixLength) {
    prefix = prefix.substring(0, _maxProjectPrefixLength);
  }
  prefix = prefix.replaceFirst(RegExp(r'-+$'), '');

  return '$prefix$_projectSuffix';
}

String inaiFallbackProjectId(String projectId, String accountId) {
  final normalizedAccountId = accountId.toLowerCase().replaceAll(
    RegExp(r'[^a-z0-9]'),
    '',
  );
  if (normalizedAccountId.isEmpty) {
    throw const FormatException(
      'A Google account ID is required to name a fallback project.',
    );
  }

  final accountSuffix = normalizedAccountId.length > 8
      ? normalizedAccountId.substring(normalizedAccountId.length - 8)
      : normalizedAccountId;
  final emailPrefix = projectId.endsWith(_projectSuffix)
      ? projectId.substring(0, projectId.length - _projectSuffix.length)
      : projectId;
  final prefixLength = 30 - _projectSuffix.length - accountSuffix.length - 1;
  final prefix = emailPrefix
      .substring(
        0,
        emailPrefix.length < prefixLength ? emailPrefix.length : prefixLength,
      )
      .replaceFirst(RegExp(r'-+$'), '');

  return '$prefix$_projectSuffix-$accountSuffix';
}

abstract interface class InaiProjectRepository {
  Future<FirebridgeProject> findOrCreateProject(
    String projectId, {
    String? preferredProjectId,
    required void Function(String message) onProgress,
  });

  Future<FirebridgeProject> createFallbackProject(
    String projectId, {
    required void Function(String message) onProgress,
  });
}

class FirebridgeInaiProjectRepository implements InaiProjectRepository {
  FirebridgeInaiProjectRepository({FirebridgeProjectService? projectService})
    : _projectService = projectService ?? Firebridge.projects;

  final FirebridgeProjectService _projectService;

  @override
  Future<FirebridgeProject> findOrCreateProject(
    String projectId, {
    String? preferredProjectId,
    required void Function(String message) onProgress,
  }) async {
    onProgress('Looking for your INAI cloud in Google Cloud…');
    final projects = await _projectService.list();
    if (preferredProjectId != null) {
      for (final project in projects) {
        if (project.projectId == preferredProjectId) {
          return _inspectExistingProject(project, onProgress);
        }
      }
    }
    for (final project in projects) {
      if (project.projectId == projectId) {
        return _inspectExistingProject(project, onProgress);
      }
    }

    onProgress('Project not found. Creating your INAI cloud…');
    final project = await _projectService.create(
      name: projectId,
      projectId: projectId,
      location: 'nam5',
      onProgress: (_, message) => onProgress(message),
    );
    return project;
  }

  @override
  Future<FirebridgeProject> createFallbackProject(
    String projectId, {
    required void Function(String message) onProgress,
  }) async {
    onProgress('Checking for your separate INAI cloud…');
    final projects = await _projectService.list();
    for (final project in projects) {
      if (project.projectId == projectId) {
        return _inspectExistingProject(project, onProgress);
      }
    }

    onProgress('Creating a separate INAI cloud…');
    final project = await _projectService.create(
      name: projectId,
      projectId: projectId,
      location: 'nam5',
      onProgress: (_, message) => onProgress(message),
    );
    return project;
  }

  Future<FirebridgeProject> _inspectExistingProject(
    FirebridgeProject project,
    void Function(String message) onProgress,
  ) async {
    onProgress('Checking Firebase and Firestore readiness…');
    final inspected = await _projectService.inspect(project.projectId);
    return project.copyWith(
      isFirebaseEnabled: inspected.isFirebaseEnabled,
      isFirestoreActive: inspected.isFirestoreActive,
      firestoreState: inspected.firestoreState,
      firestoreLocation: inspected.firestoreLocation,
    );
  }
}

class ProjectBootstrapViewModel extends ChangeNotifier {
  ProjectBootstrapViewModel({required this.repository});

  final InaiProjectRepository repository;

  FirebridgeProject? _project;
  bool _isRunning = false;
  String? _projectId;
  String? _fallbackProjectId;
  String? _progressMessage;
  String? _errorMessage;
  int _requestGeneration = 0;

  FirebridgeProject? get project => _project;
  bool get isRunning => _isRunning;
  String? get projectId => _projectId;
  String? get progressMessage => _progressMessage;
  String? get errorMessage => _errorMessage;

  Future<void> resolveForEmail(String email, {String? accountId}) async {
    if (_isRunning) return;

    final requestGeneration = ++_requestGeneration;
    _isRunning = true;
    _project = null;
    _errorMessage = null;
    _progressMessage = 'Preparing your private cloud…';
    notifyListeners();

    try {
      _projectId = inaiProjectIdForEmail(email);
      _fallbackProjectId = accountId == null || accountId.isEmpty
          ? null
          : inaiFallbackProjectId(_projectId!, accountId);
      final project = await repository.findOrCreateProject(
        _projectId!,
        preferredProjectId: _fallbackProjectId,
        onProgress: (message) {
          if (requestGeneration != _requestGeneration) return;
          _progressMessage = message;
          notifyListeners();
        },
      );
      if (requestGeneration == _requestGeneration) _project = project;
    } catch (error) {
      if (requestGeneration == _requestGeneration) {
        _errorMessage = error.toString();
      }
    } finally {
      if (requestGeneration == _requestGeneration) {
        _isRunning = false;
        notifyListeners();
      }
    }
  }

  Future<FirebridgeProject> createFallbackProject() async {
    if (_isRunning) {
      throw StateError('Project setup is already in progress.');
    }
    final projectId = _fallbackProjectId;
    if (projectId == null) {
      throw StateError(
        'INAI could not create a unique project for this Google account. '
        'Sign out and sign in again, then retry.',
      );
    }

    final requestGeneration = ++_requestGeneration;
    _isRunning = true;
    _errorMessage = null;
    _progressMessage = 'Creating a separate INAI cloud…';
    notifyListeners();
    try {
      final project = await repository.createFallbackProject(
        projectId,
        onProgress: (message) {
          if (requestGeneration != _requestGeneration) return;
          _progressMessage = message;
          notifyListeners();
        },
      );
      if (requestGeneration != _requestGeneration) {
        throw StateError('Project setup was cancelled.');
      }
      _project = project;
      _projectId = _project!.projectId;
      return _project!;
    } catch (error) {
      if (requestGeneration == _requestGeneration) {
        _errorMessage = error.toString();
      }
      rethrow;
    } finally {
      if (requestGeneration == _requestGeneration) {
        _isRunning = false;
        notifyListeners();
      }
    }
  }

  void updateProject(FirebridgeProject project) {
    final currentProject = _project;
    if (currentProject == null ||
        currentProject.projectId != project.projectId) {
      return;
    }
    _project = project.copyWith(
      projectNumber: currentProject.projectNumber,
      name: currentProject.name,
      lifecycleState: currentProject.lifecycleState,
    );
    notifyListeners();
  }

  void reset() {
    _requestGeneration++;
    _project = null;
    _isRunning = false;
    _projectId = null;
    _fallbackProjectId = null;
    _progressMessage = null;
    _errorMessage = null;
    notifyListeners();
  }
}
