import 'dart:async';

import 'package:firebridge_flutter/firebridge_flutter.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:qr_flutter/qr_flutter.dart';

import 'app_config.dart';
import '../features/auth/google_web_sign_in_button.dart';
import '../features/connection/peer_chat.dart';
import '../features/workspace/cloud_probe.dart';
import '../features/workspace/project_bootstrap.dart';

const _ink = Color(0xFF17324A);
const _blue = Color(0xFF286B83);
const _teal = Color(0xFF197C78);
const _mist = Color(0xFFF0F6F8);
const _line = Color(0xFFD8E5E9);
const _muted = Color(0xFF5C707C);
const _amber = Color(0xFF94631A);

class InaiApp extends StatelessWidget {
  const InaiApp({super.key});

  @override
  Widget build(BuildContext context) {
    final colorScheme =
        ColorScheme.fromSeed(
          seedColor: _blue,
          brightness: Brightness.light,
        ).copyWith(
          primary: _blue,
          secondary: _teal,
          surface: Colors.white,
          onSurface: _ink,
        );

    return MaterialApp(
      title: 'INAI',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: colorScheme,
        scaffoldBackgroundColor: _mist,
        appBarTheme: const AppBarTheme(
          backgroundColor: _mist,
          foregroundColor: _ink,
          elevation: 0,
          centerTitle: false,
        ),
        textTheme: ThemeData.light().textTheme.apply(
          bodyColor: _ink,
          displayColor: _ink,
        ),
      ),
      home: const _RootScreen(),
    );
  }
}

class _RootScreen extends StatefulWidget {
  const _RootScreen();

  @override
  State<_RootScreen> createState() => _RootScreenState();
}

class _RootScreenState extends State<_RootScreen> {
  late final ProjectBootstrapViewModel _projectBootstrap;
  CloudProbeViewModel? _probeViewModel;
  String? _probeProjectId;
  bool _isSigningOut = false;

  @override
  void initState() {
    super.initState();
    _projectBootstrap = ProjectBootstrapViewModel(
      repository: FirebridgeInaiProjectRepository(),
    );
    if (Firebridge.auth.isSignedIn) {
      _resolveProject();
    }
  }

  void _resolveProject() {
    final email = Firebridge.auth.currentUser?.email;
    if (email != null) {
      _projectBootstrap.resolveForEmail(
        email,
        accountId: Firebridge.auth.currentUser?.id,
      );
    }
  }

  void _onSignedIn() {
    setState(() {});
    _resolveProject();
  }

  Future<void> _signOut() async {
    if (_isSigningOut) return;
    _isSigningOut = true;

    final signOutOperation = Firebridge.auth.signOut();
    _probeViewModel?.dispose();
    _projectBootstrap.reset();
    if (mounted) {
      setState(() {
        _probeViewModel = null;
        _probeProjectId = null;
      });
    }

    Object? signOutError;
    try {
      await signOutOperation;
    } catch (error) {
      signOutError = error;
    }
    if (!mounted) return;
    _isSigningOut = false;
    if (signOutError != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Signed out, but saved credentials need attention: $signOutError',
          ),
        ),
      );
    }
  }

  @override
  void dispose() {
    _probeViewModel?.dispose();
    _projectBootstrap.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!Firebridge.auth.isSignedIn) {
      return _SignInScreen(onSignedIn: _onSignedIn);
    }

    return ListenableBuilder(
      listenable: _projectBootstrap,
      builder: (context, _) {
        final project = _projectBootstrap.project;
        if (project == null) {
          return _ProjectBootstrapScreen(
            viewModel: _projectBootstrap,
            onRetry: _resolveProject,
            onSignOut: _signOut,
          );
        }

        if (_probeProjectId != project.projectId) {
          _probeViewModel?.dispose();
          _probeProjectId = project.projectId;
          _probeViewModel = CloudProbeViewModel(
            repository: FirebridgeCloudProbeRepository(),
            projectId: project.projectId,
          );
        }

        return _WorkspaceScreen(
          project: project,
          userDisplayName:
              Firebridge.auth.currentUser?.displayName ?? 'INAI user',
          viewModel: _probeViewModel!,
          onProjectPrepared: _projectBootstrap.updateProject,
          onSignOut: _signOut,
        );
      },
    );
  }
}

class _SignInScreen extends StatefulWidget {
  const _SignInScreen({required this.onSignedIn});

  final VoidCallback onSignedIn;

  @override
  State<_SignInScreen> createState() => _SignInScreenState();
}

class _SignInScreenState extends State<_SignInScreen> {
  bool _isLoading = false;
  GoogleSignInAccount? _webAccount;
  StreamSubscription<GoogleSignInAuthenticationEvent>? _webAuthSubscription;

  bool get _webNeedsClientId => kIsWeb && inaiWebClientId.isEmpty;

  @override
  void initState() {
    super.initState();
    if (kIsWeb) {
      _webAuthSubscription = GoogleSignIn.instance.authenticationEvents.listen(
        _onWebAuthenticationEvent,
        onError: _onWebAuthenticationError,
      );
    }
  }

  void _onWebAuthenticationEvent(GoogleSignInAuthenticationEvent event) {
    if (!mounted) return;
    if (event is GoogleSignInAuthenticationEventSignIn) {
      setState(() => _webAccount = event.user);
    } else if (event is GoogleSignInAuthenticationEventSignOut) {
      setState(() => _webAccount = null);
    }
  }

  void _onWebAuthenticationError(Object error, StackTrace stackTrace) {
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text('Google sign-in failed: $error')));
  }

  Future<void> _authorizeWebCloudAccess() async {
    final account = _webAccount;
    if (account == null || _isLoading) return;

    setState(() => _isLoading = true);
    try {
      final authorization = await account.authorizationClient.authorizeScopes(
        Firebridge.config.scopes,
      );
      await Firebridge.auth.signInWithToken(authorization.accessToken);
      if (mounted) {
        widget.onSignedIn();
      }
    } on FirebridgeException catch (error) {
      if (mounted) {
        FirebridgeErrorDialog.show(context, error: error);
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Cloud authorization failed: $error')),
        );
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _signIn() async {
    setState(() => _isLoading = true);
    try {
      final user = await Firebridge.auth.signIn();
      if (user != null) widget.onSignedIn();
    } on FirebridgeException catch (error) {
      if (mounted) {
        FirebridgeErrorDialog.show(context, error: error);
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Google sign-in failed: $error')),
        );
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  @override
  void dispose() {
    _webAuthSubscription?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 980),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final compact = constraints.maxWidth < 680;
                  final introduction = _WelcomeCopy();
                  final signIn = _Surface(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Start with your cloud',
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                        const SizedBox(height: 8),
                        const Text(
                          'Sign in with the Google account that owns the Firebase project you want to use.',
                          style: TextStyle(color: _muted, height: 1.5),
                        ),
                        const SizedBox(height: 24),
                        if (kIsWeb && !_webNeedsClientId) ...[
                          if (_webAccount == null)
                            SizedBox(
                              height: 48,
                              child: buildGoogleWebSignInButton(),
                            )
                          else ...[
                            Row(
                              children: [
                                CircleAvatar(
                                  radius: 18,
                                  backgroundImage: _webAccount!.photoUrl == null
                                      ? null
                                      : NetworkImage(_webAccount!.photoUrl!),
                                  child: _webAccount!.photoUrl == null
                                      ? Text(
                                          _webAccount!.email[0].toUpperCase(),
                                        )
                                      : null,
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Text(
                                    _webAccount!.email,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            SizedBox(
                              width: double.infinity,
                              child: FilledButton.icon(
                                onPressed: _isLoading
                                    ? null
                                    : _authorizeWebCloudAccess,
                                icon: _isLoading
                                    ? const SizedBox.square(
                                        dimension: 18,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                        ),
                                      )
                                    : const Icon(Icons.cloud_outlined),
                                label: Text(
                                  _isLoading
                                      ? 'Authorizing…'
                                      : 'Continue to cloud access',
                                ),
                              ),
                            ),
                          ],
                        ] else
                          SizedBox(
                            width: double.infinity,
                            child: FilledButton.icon(
                              onPressed: _isLoading || _webNeedsClientId
                                  ? null
                                  : _signIn,
                              icon: _isLoading
                                  ? const SizedBox.square(
                                      dimension: 18,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Icon(Icons.login),
                              label: Text(
                                _webNeedsClientId
                                    ? 'Configure Google sign-in first'
                                    : 'Continue with Google',
                              ),
                            ),
                          ),
                        if (kIsWeb && !_webNeedsClientId) ...[
                          const SizedBox(height: 12),
                          const Text(
                            'First confirm your Google account, then allow INAI to access your cloud projects.',
                            style: TextStyle(color: _muted, height: 1.45),
                          ),
                        ],
                        if (_webNeedsClientId) ...[
                          const SizedBox(height: 16),
                          const _SetupNote(
                            title: 'Web OAuth client ID required',
                            body:
                                'Create a Google OAuth Web client, add your app origin, then run with --dart-define=INAI_WEB_CLIENT_ID=your-client-id. The client ID is public configuration, not a secret.',
                          ),
                        ],
                        const SizedBox(height: 16),
                        const Text(
                          'INAI uses the Firebridge package for Google sign-in and your own cloud project. It does not create an INAI-owned chat database.',
                          style: TextStyle(color: _muted, height: 1.5),
                        ),
                      ],
                    ),
                  );

                  if (compact) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        introduction,
                        const SizedBox(height: 24),
                        signIn,
                      ],
                    );
                  }
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Expanded(child: introduction),
                      const SizedBox(width: 56),
                      Expanded(child: signIn),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _WelcomeCopy extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _BrandMark(),
        const SizedBox(height: 32),
        Text(
          'Your cloud.\nYour conversation.',
          style: Theme.of(context).textTheme.displaySmall?.copyWith(
            fontWeight: FontWeight.w700,
            height: 1.08,
            letterSpacing: -1.2,
          ),
        ),
        const SizedBox(height: 18),
        const Text(
          'A private chat concept where each person keeps their own data in their own Firebase project.',
          style: TextStyle(fontSize: 17, color: _muted, height: 1.55),
        ),
        const SizedBox(height: 24),
        const _TruthLine(
          icon: Icons.cloud_outlined,
          text: 'Your Firebase project stays yours.',
        ),
        const SizedBox(height: 12),
        const _TruthLine(
          icon: Icons.lock_outline,
          text: 'No central INAI message store.',
        ),
      ],
    );
  }
}

class _ProjectBootstrapScreen extends StatelessWidget {
  const _ProjectBootstrapScreen({
    required this.viewModel,
    required this.onRetry,
    required this.onSignOut,
  });

  final ProjectBootstrapViewModel viewModel;
  final VoidCallback onRetry;
  final VoidCallback onSignOut;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const _BrandMark(compact: true),
        actions: [
          TextButton.icon(
            onPressed: onSignOut,
            icon: const Icon(Icons.logout_outlined),
            label: const Text('Sign out'),
          ),
          const SizedBox(width: 12),
        ],
      ),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: _Surface(
              child: ListenableBuilder(
                listenable: viewModel,
                builder: (context, _) {
                  final error = viewModel.errorMessage;
                  final invalidCredentials =
                      error?.toLowerCase().contains(
                            'invalid authentication credentials',
                          ) ==
                          true ||
                      error?.contains('FB_API_ERROR_401') == true;
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const _IconTile(
                        icon: Icons.cloud_sync_outlined,
                        color: _teal,
                      ),
                      const SizedBox(height: 18),
                      Text(
                        error == null
                            ? 'Preparing your INAI cloud'
                            : 'Cloud setup needs attention',
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        viewModel.projectId == null
                            ? 'INAI checks for a project based on your Google account.'
                            : 'INAI will use this project if it exists, otherwise it will create it.',
                        style: const TextStyle(color: _muted, height: 1.5),
                      ),
                      if (viewModel.projectId case final projectId?) ...[
                        const SizedBox(height: 18),
                        const Text(
                          'Project ID',
                          style: TextStyle(color: _muted, fontSize: 12),
                        ),
                        const SizedBox(height: 4),
                        SelectableText(
                          projectId,
                          style: const TextStyle(
                            fontFamily: 'monospace',
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                      if (viewModel.isRunning) ...[
                        const SizedBox(height: 22),
                        const LinearProgressIndicator(),
                      ],
                      if (viewModel.progressMessage != null) ...[
                        const SizedBox(height: 12),
                        Text(
                          viewModel.progressMessage!,
                          style: const TextStyle(color: _muted, height: 1.5),
                        ),
                      ],
                      if (error != null) ...[
                        const SizedBox(height: 16),
                        _SetupNote(
                          title: invalidCredentials
                              ? 'Google sign-in expired'
                              : 'Could not prepare the project',
                          body: invalidCredentials
                              ? 'Google rejected the saved access token. Sign '
                                    'out and sign in again to get a fresh token. '
                                    'Your cloud project and its data will not '
                                    'be deleted.'
                              : error,
                        ),
                        const SizedBox(height: 16),
                        FilledButton.icon(
                          onPressed: viewModel.isRunning ? null : onRetry,
                          icon: const Icon(Icons.refresh),
                          label: const Text('Try again'),
                        ),
                        const SizedBox(height: 8),
                        OutlinedButton.icon(
                          onPressed: onSignOut,
                          icon: const Icon(Icons.logout_outlined),
                          label: const Text('Sign out and reconnect'),
                        ),
                      ],
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _WorkspaceScreen extends StatefulWidget {
  const _WorkspaceScreen({
    required this.project,
    required this.userDisplayName,
    required this.viewModel,
    required this.onProjectPrepared,
    required this.onSignOut,
  });

  final FirebridgeProject project;
  final String userDisplayName;
  final CloudProbeViewModel viewModel;
  final ValueChanged<FirebridgeProject> onProjectPrepared;
  final VoidCallback onSignOut;

  @override
  State<_WorkspaceScreen> createState() => _WorkspaceScreenState();
}

class _WorkspaceScreenState extends State<_WorkspaceScreen> {
  int _selectedPage = 0;

  void _selectPage(int index) {
    if (index == 1 && !widget.project.isReady) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Set up this project from Overview before opening Messages.',
          ),
        ),
      );
      return;
    }
    setState(() => _selectedPage = index);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const _BrandMark(compact: true),
        actions: [
          IconButton(
            tooltip: 'Sign out',
            onPressed: widget.onSignOut,
            icon: const Icon(Icons.logout_outlined),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final content = _selectedPage == 0
              ? _OverviewPage(
                  project: widget.project,
                  viewModel: widget.viewModel,
                  onProjectPrepared: widget.onProjectPrepared,
                )
              : _ConnectionPage(
                  ownerProjectId: widget.project.projectId,
                  userDisplayName: widget.userDisplayName,
                );

          if (constraints.maxWidth >= 820) {
            return Row(
              children: [
                NavigationRail(
                  selectedIndex: _selectedPage,
                  onDestinationSelected: _selectPage,
                  labelType: NavigationRailLabelType.all,
                  destinations: const [
                    NavigationRailDestination(
                      icon: Icon(Icons.space_dashboard_outlined),
                      selectedIcon: Icon(Icons.space_dashboard),
                      label: Text('Overview'),
                    ),
                    NavigationRailDestination(
                      icon: Icon(Icons.chat_bubble_outline),
                      selectedIcon: Icon(Icons.chat_bubble),
                      label: Text('Messages'),
                    ),
                  ],
                ),
                const VerticalDivider(width: 1, thickness: 1, color: _line),
                Expanded(child: content),
              ],
            );
          }

          return Column(
            children: [
              Expanded(child: content),
              NavigationBar(
                selectedIndex: _selectedPage,
                onDestinationSelected: _selectPage,
                destinations: const [
                  NavigationDestination(
                    icon: Icon(Icons.space_dashboard_outlined),
                    selectedIcon: Icon(Icons.space_dashboard),
                    label: 'Overview',
                  ),
                  NavigationDestination(
                    icon: Icon(Icons.chat_bubble_outline),
                    selectedIcon: Icon(Icons.chat_bubble),
                    label: 'Messages',
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}

class _OverviewPage extends StatelessWidget {
  const _OverviewPage({
    required this.project,
    required this.viewModel,
    required this.onProjectPrepared,
  });

  final FirebridgeProject project;
  final CloudProbeViewModel viewModel;
  final ValueChanged<FirebridgeProject> onProjectPrepared;

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 980),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Your cloud is yours.',
                style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.6,
                ),
              ),
              const SizedBox(height: 8),
              const Text(
                'INAI is connected to your private cloud. Open Messages to invite someone and start an encrypted conversation.',
                style: TextStyle(color: _muted, height: 1.5),
              ),
              const SizedBox(height: 22),
              _CloudProjectCard(project: project),
              const SizedBox(height: 16),
              _CloudCheckCard(
                project: project,
                viewModel: viewModel,
                onProjectPrepared: onProjectPrepared,
              ),
              const SizedBox(height: 16),
              const _BoundaryCard(),
              const SizedBox(height: 24),
              Text(
                'Build status',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 12),
              const _BuildStatusList(),
            ],
          ),
        ),
      ],
    );
  }
}

class _CloudProjectCard extends StatelessWidget {
  const _CloudProjectCard({required this.project});

  final FirebridgeProject project;

  @override
  Widget build(BuildContext context) {
    return _Surface(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const _IconTile(icon: Icons.cloud_done_outlined, color: _teal),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      project.name,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 3),
                    const Text(
                      'Selected Google Cloud project',
                      style: TextStyle(color: _muted),
                    ),
                  ],
                ),
              ),
              _StatePill(
                label: project.isReady
                    ? 'Ready for INAI'
                    : project.isFirebaseEnabled
                    ? 'Firebase enabled'
                    : 'Cloud only',
                color: project.isFirebaseEnabled ? _teal : _amber,
              ),
            ],
          ),
          const SizedBox(height: 18),
          const Divider(color: _line, height: 1),
          const SizedBox(height: 14),
          const Text(
            'Project ID',
            style: TextStyle(color: _muted, fontSize: 12),
          ),
          const SizedBox(height: 4),
          SelectableText(
            project.projectId,
            style: const TextStyle(
              fontWeight: FontWeight.w600,
              fontFamily: 'monospace',
            ),
          ),
        ],
      ),
    );
  }
}

class _CloudCheckCard extends StatelessWidget {
  const _CloudCheckCard({
    required this.project,
    required this.viewModel,
    required this.onProjectPrepared,
  });

  final FirebridgeProject project;
  final CloudProbeViewModel viewModel;
  final ValueChanged<FirebridgeProject> onProjectPrepared;

  Future<void> _prepareProject(BuildContext context) async {
    final shouldPrepare = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Set up this project for INAI?'),
        content: const Text(
          'INAI will attach Firebase, create the default Firestore database, '
          'and install rules that allow public reads of encrypted chat '
          'messages only. Public writes and all other Firestore access remain '
          'denied. Existing '
          'data is not deleted, and existing custom rules are never '
          'replaced unless they exactly match a known previous INAI ruleset. The database '
          'location cannot be changed later, and Google Cloud usage may incur '
          'charges.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Set up project'),
          ),
        ],
      ),
    );
    if (shouldPrepare != true || !context.mounted) return;

    final preparedProject = await viewModel.prepareProject();
    if (preparedProject != null) {
      onProjectPrepared(preparedProject);
    }
  }

  @override
  Widget build(BuildContext context) {
    return _Surface(
      child: ListenableBuilder(
        listenable: viewModel,
        builder: (context, _) {
          final isReady = viewModel.preparedProject?.isReady ?? project.isReady;
          final successful = viewModel.hasSucceeded;
          final error = viewModel.errorMessage;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const _IconTile(
                    icon: Icons.fact_check_outlined,
                    color: _blue,
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          isReady
                              ? 'Your project is ready for INAI'
                              : 'Set up this project for INAI',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        const SizedBox(height: 5),
                        Text(
                          isReady
                              ? 'Run a temporary access check, or add a sample document that stays in your Firestore.'
                              : 'INAI can set up Firebase, Firestore, and public-read encrypted-message rules without enabling Firebase Authentication.',
                          style: TextStyle(color: _muted, height: 1.45),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed:
                    viewModel.isPreparingProject ||
                        viewModel.isRunning ||
                        viewModel.isAddingTestDocument
                    ? null
                    : () => _prepareProject(context),
                icon: viewModel.isPreparingProject
                    ? const SizedBox.square(
                        dimension: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.cloud_sync_outlined),
                label: Text(
                  viewModel.isPreparingProject
                      ? 'Setting up…'
                      : isReady
                      ? 'Check setup'
                      : 'Set up this project',
                ),
              ),
              if (viewModel.preparationProgress case final progress?) ...[
                const SizedBox(height: 8),
                Text(progress, style: const TextStyle(color: _muted)),
              ],
              if (viewModel.preparationErrorMessage case final setupError?) ...[
                const SizedBox(height: 8),
                _InlineStatus(
                  icon: Icons.error_outline,
                  color: Theme.of(context).colorScheme.error,
                  text: setupError,
                ),
              ],
              if (!isReady) ...[
                const SizedBox(height: 12),
                const Text(
                  'Set up the project before running Firestore checks or adding a test document.',
                  style: TextStyle(color: _muted, fontSize: 12, height: 1.45),
                ),
              ],
              if (isReady) ...[
                const SizedBox(height: 16),
                const Divider(color: _line, height: 1),
                const SizedBox(height: 16),
                Wrap(
                  spacing: 12,
                  runSpacing: 10,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    FilledButton.tonalIcon(
                      onPressed:
                          viewModel.isRunning ||
                              viewModel.isAddingTestDocument ||
                              viewModel.isPreparingProject
                          ? null
                          : viewModel.runCheck,
                      icon: viewModel.isRunning
                          ? const SizedBox.square(
                              dimension: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.play_arrow),
                      label: Text(
                        viewModel.isRunning ? 'Checking…' : 'Run cloud check',
                      ),
                    ),
                    OutlinedButton.icon(
                      onPressed:
                          viewModel.isRunning ||
                              viewModel.isAddingTestDocument ||
                              viewModel.isPreparingProject
                          ? null
                          : viewModel.addTestDocument,
                      icon: viewModel.isAddingTestDocument
                          ? const SizedBox.square(
                              dimension: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.note_add_outlined),
                      label: Text(
                        viewModel.isAddingTestDocument
                            ? 'Adding…'
                            : 'Add test document',
                      ),
                    ),
                    if (successful)
                      const _InlineStatus(
                        icon: Icons.check_circle_outline,
                        color: _teal,
                        text: 'Write, read and cleanup succeeded.',
                      ),
                    if (error != null)
                      _InlineStatus(
                        icon: Icons.error_outline,
                        color: Theme.of(context).colorScheme.error,
                        text: error,
                      ),
                    if (viewModel.testDocumentId != null)
                      const _InlineStatus(
                        icon: Icons.check_circle_outline,
                        color: _teal,
                        text: 'Test document added.',
                      ),
                  ],
                ),
                if (viewModel.testDocumentId != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    'Collection: inai_test_documents. '
                    'Document ID: ${viewModel.testDocumentId}',
                    style: const TextStyle(color: _muted, fontSize: 12),
                  ),
                ],
                if (viewModel.testDocumentErrorMessage != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    viewModel.testDocumentErrorMessage!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                const Text(
                  'The cloud check validates Firestore access only. It does not test peer permissions or security rules.',
                  style: TextStyle(color: _muted, fontSize: 12, height: 1.45),
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}

class _BoundaryCard extends StatelessWidget {
  const _BoundaryCard();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: const Color(0xFFE5F1F2),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xFFC9DFE1)),
      ),
      child: const Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.info_outline, color: _teal),
          SizedBox(width: 12),
          Expanded(
            child: Text(
              'A QR invite identifies a Firebase project, but does not prove who owns it. INAI checks the project profile, asks the recipient to confirm, and requires the project owner to approve each request.',
              style: TextStyle(color: _ink, height: 1.5),
            ),
          ),
        ],
      ),
    );
  }
}

class _BuildStatusList extends StatelessWidget {
  const _BuildStatusList();

  @override
  Widget build(BuildContext context) {
    return const Column(
      children: [
        _BuildStatusRow(
          icon: Icons.check_circle,
          color: _teal,
          title: 'Connect your own cloud',
          detail: 'Google sign-in and Firebridge project selection.',
          status: 'In this POC',
        ),
        SizedBox(height: 10),
        _BuildStatusRow(
          icon: Icons.check_circle,
          color: _teal,
          title: 'Exchange mutual QR identities',
          detail: 'Signed pre-key bundles and local private-key storage.',
          status: 'In this POC',
        ),
        SizedBox(height: 10),
        _BuildStatusRow(
          icon: Icons.check_circle,
          color: _teal,
          title: 'Synchronize encrypted conversations',
          detail: 'Public reads are limited to encrypted message documents.',
          status: 'Needs live-project verification',
        ),
      ],
    );
  }
}

class _ConnectionPage extends StatefulWidget {
  const _ConnectionPage({
    required this.ownerProjectId,
    required this.userDisplayName,
  });

  final String ownerProjectId;
  final String userDisplayName;

  @override
  State<_ConnectionPage> createState() => _ConnectionPageState();
}

class _ConnectionPageState extends State<_ConnectionPage> {
  final _messageController = TextEditingController();
  late final PeerChatViewModel _viewModel = PeerChatViewModel(
    repository: FirebasePeerChatRepository(),
  );

  Future<void> _prepareInvite() async {
    await _viewModel.setupOwner(
      projectId: widget.ownerProjectId,
      displayName: widget.userDisplayName,
    );
  }

  Future<bool> _ensureOwner() async {
    if (_viewModel.owner == null) await _prepareInvite();
    return _viewModel.owner != null;
  }

  Future<void> _addPerson() async {
    final method = await showModalBottomSheet<_InviteEntryMethod>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Add a person',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 8),
              const Text(
                'Connect by scanning their QR or pasting an invite code.',
                style: TextStyle(color: _muted),
              ),
              const SizedBox(height: 12),
              ListTile(
                leading: const Icon(Icons.qr_code_scanner),
                title: const Text('Scan QR'),
                subtitle: const Text('Use your camera'),
                onTap: () => Navigator.pop(context, _InviteEntryMethod.scan),
              ),
              ListTile(
                leading: const Icon(Icons.content_paste),
                title: const Text('Paste invite'),
                subtitle: const Text('Use a code copied from INAI'),
                onTap: () => Navigator.pop(context, _InviteEntryMethod.paste),
              ),
            ],
          ),
        ),
      ),
    );
    if (method == null || !mounted || !await _ensureOwner() || !mounted) {
      return;
    }

    final payload = await showDialog<String>(
      context: context,
      builder: (context) => method == _InviteEntryMethod.scan
          ? const _InviteScannerDialog()
          : const _InvitePasteDialog(),
    );
    if (payload == null || !mounted) return;
    await _handleQrPayload(payload);
  }

  Future<void> _showMyQr() async {
    if (!await _ensureOwner() || !mounted) return;
    if (_viewModel.owner!.invite.expiresAt.isBefore(DateTime.now().toUtc())) {
      await _prepareInvite();
    }
    if (!mounted ||
        _viewModel.owner == null ||
        !_viewModel.owner!.invite.expiresAt.isAfter(DateTime.now().toUtc())) {
      return;
    }
    final owner = _viewModel.owner!;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Your invite QR'),
        content: SizedBox(
          width: 280,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                color: Colors.white,
                child: QrImageView(
                  data: owner.invite.toQrPayload(),
                  size: 240,
                  semanticsLabel:
                      'INAI invitation for ${owner.endpoint.username}',
                ),
              ),
              const SizedBox(height: 12),
              Text(
                'Ask the other person to scan this. It expires at '
                '${TimeOfDay.fromDateTime(owner.invite.expiresAt.toLocal()).format(context)}.',
                textAlign: TextAlign.center,
                style: const TextStyle(color: _muted),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: _copyInvite, child: const Text('Copy invite')),
          TextButton(
            onPressed: _createNewInvite,
            child: const Text('New invite'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Done'),
          ),
        ],
      ),
    );
  }

  Future<void> _createNewInvite() async {
    final oldInviteId = _viewModel.owner?.invite.invitationId;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Create a new invite?'),
        content: const Text(
          'This device will accept only the new invite response. A response '
          'made from the old invite cannot complete the connection. Existing '
          'conversations will stay unchanged.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Create new invite'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    Navigator.of(context).pop();
    await _prepareInvite();
    final owner = _viewModel.owner;
    if (!mounted ||
        owner == null ||
        owner.invite.invitationId == oldInviteId ||
        _viewModel.errorMessage != null) {
      return;
    }
    await _showMyQr();
  }

  Future<void> _resetPendingConnection(PeerChatConnection connection) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Reset this pending attempt?'),
        content: const Text(
          'This clears the attempt’s local handshake keys and pending entry '
          'on this device only. It does not delete anything from Firebase or '
          'the other person’s device. Both people should reset their pending '
          'attempt, then retry with a new invite.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Reset attempt'),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      await _viewModel.removePendingConnection(connection);
    }
  }

  Future<void> _handleQrPayload(String payload) async {
    late final Object qr;
    try {
      qr = parsePeerQrPayload(payload);
    } on FormatException catch (error) {
      _showMessage(error.message);
      return;
    } catch (error) {
      _showMessage('Could not read the INAI QR: $error');
      return;
    }

    if (qr is PeerInvite) {
      final invite = qr;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text('Respond to ${invite.endpoint.username}?'),
          content: Text(
            'Firebase project: ${invite.endpoint.projectId}\n'
            'Identity fingerprint: ${invite.endpoint.userId}\n\n'
            'Your response QR shares your public project configuration and '
            'encryption public keys. Neither QR contains private keys or '
            'Google credentials. Only continue if you trust this person.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Create response QR'),
            ),
          ],
        ),
      );
      if (confirmed == true && mounted) {
        await _viewModel.respondToInvite(invite);
      }
      return;
    }

    if (qr is! PeerResponse) {
      _showMessage('This is not a supported INAI QR.');
      return;
    }
    final response = qr;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Connect with ${response.endpoint.username}?'),
        content: Text(
          'Firebase project: ${response.endpoint.projectId}\n'
          'Identity fingerprint: ${response.endpoint.userId}\n\n'
          'This response matches the invitation you showed. Encrypted '
          'messages will be written to each person’s own Firestore. The peer '
          'project allows unauthenticated reads of ciphertext only; message '
          'writes from the public client are denied.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Confirm connection'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _viewModel.confirmResponse(response);
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _copyInvite() async {
    final payload = _viewModel.owner?.invite.toQrPayload();
    if (payload == null) return;
    await Clipboard.setData(ClipboardData(text: payload));
    if (mounted) {
      _showMessage('Invite code copied. Share it only with someone you trust.');
    }
  }

  Future<void> _copyResponse() async {
    final payload = _viewModel.response?.toQrPayload();
    if (payload == null) return;
    await Clipboard.setData(ClipboardData(text: payload));
    if (mounted) {
      _showMessage('Response QR copied. Share it only with the inviter.');
    }
  }

  Future<void> _sendMessage() async {
    final text = _messageController.text;
    await _viewModel.sendMessage(text);
    if (_viewModel.errorMessage == null) _messageController.clear();
  }

  @override
  void dispose() {
    _messageController.dispose();
    _viewModel.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _viewModel,
      builder: (context, _) {
        final activeConnection = _viewModel.connection;
        return Padding(
          padding: const EdgeInsets.all(20),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1320),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  LayoutBuilder(
                    builder: (context, constraints) {
                      final title = Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Messages',
                            style: Theme.of(context).textTheme.headlineSmall
                                ?.copyWith(fontWeight: FontWeight.w700),
                          ),
                          const SizedBox(height: 3),
                          const Text(
                            'Private conversations, held in your own cloud.',
                            style: TextStyle(color: _muted),
                          ),
                        ],
                      );
                      final actions = Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          OutlinedButton.icon(
                            onPressed:
                                _viewModel.isSettingUp ||
                                    _viewModel.isConnecting
                                ? null
                                : _showMyQr,
                            icon: const Icon(Icons.qr_code_2),
                            label: const Text('My QR'),
                          ),
                          FilledButton.icon(
                            onPressed:
                                _viewModel.isSettingUp ||
                                    _viewModel.isConnecting
                                ? null
                                : _addPerson,
                            icon: const Icon(Icons.person_add_alt_1),
                            label: const Text('Add person'),
                          ),
                        ],
                      );
                      if (constraints.maxWidth < 540) {
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            title,
                            const SizedBox(height: 12),
                            actions,
                          ],
                        );
                      }
                      return Row(
                        children: [
                          Expanded(child: title),
                          actions,
                        ],
                      );
                    },
                  ),
                  if (_viewModel.isSettingUp || _viewModel.isConnecting) ...[
                    const SizedBox(height: 12),
                    const LinearProgressIndicator(),
                  ],
                  if (_viewModel.errorMessage != null) ...[
                    const SizedBox(height: 12),
                    _SetupNote(
                      title: 'Could not complete that action',
                      body: _viewModel.errorMessage!,
                    ),
                  ],
                  const SizedBox(height: 18),
                  Expanded(
                    child: _viewModel.isChatOpen && activeConnection != null
                        ? _PeerChatPanel(
                            connection: activeConnection,
                            messages: _viewModel.messages,
                            isLoading: _viewModel.isLoadingMessages,
                            isSending: _viewModel.isSending,
                            messageController: _messageController,
                            onBack: _viewModel.closeChat,
                            onSend: _sendMessage,
                            canResetPending:
                                !activeConnection.peerHandshakeReceived,
                            onResetPending: () =>
                                _resetPendingConnection(activeConnection),
                          )
                        : LayoutBuilder(
                            builder: (context, constraints) {
                              if (constraints.maxWidth >= 820) {
                                return Row(
                                  children: [
                                    SizedBox(
                                      width: 330,
                                      child: _buildConversationList(context),
                                    ),
                                    const SizedBox(width: 16),
                                    Expanded(
                                      child: _buildConversationDetail(context),
                                    ),
                                  ],
                                );
                              }
                              if (activeConnection != null ||
                                  _viewModel.response != null) {
                                return _buildConversationDetail(context);
                              }
                              return _buildConversationList(context);
                            },
                          ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildConversationList(BuildContext context) {
    final connections = _viewModel.connections;
    return _Surface(
      child: connections.isEmpty
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Conversations',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 8),
                const Expanded(
                  child: Center(
                    child: Text(
                      'No conversations yet.\nAdd someone to get started.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: _muted, height: 1.5),
                    ),
                  ),
                ),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Conversations',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 10),
                Expanded(
                  child: ListView.separated(
                    itemCount: connections.length,
                    separatorBuilder: (context, index) =>
                        const SizedBox(height: 4),
                    itemBuilder: (context, index) {
                      final connection = connections[index];
                      final lastMessage = connection.localMessages.isEmpty
                          ? null
                          : connection.localMessages.last;
                      final selected =
                          _viewModel.connection?.chatId == connection.chatId;
                      return Material(
                        color: selected ? _mist : Colors.transparent,
                        borderRadius: BorderRadius.circular(14),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(14),
                          onTap: () => _viewModel.openConnection(connection),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 12,
                            ),
                            child: Row(
                              children: [
                                CircleAvatar(
                                  backgroundColor: connection.isEstablished
                                      ? _teal.withValues(alpha: 0.12)
                                      : _amber.withValues(alpha: 0.14),
                                  foregroundColor: connection.isEstablished
                                      ? _teal
                                      : _amber,
                                  child: Icon(
                                    connection.isEstablished
                                        ? Icons.lock_outline
                                        : Icons.hourglass_top,
                                    size: 20,
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        connection.peerEndpoint.username,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                      const SizedBox(height: 3),
                                      Text(
                                        lastMessage?.text ??
                                            (connection.isEstablished
                                                ? connection
                                                          .peerHandshakeReceived
                                                      ? 'End-to-end encrypted'
                                                      : 'Waiting for first secure reply'
                                                : 'Waiting for QR confirmation'),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          color: _muted,
                                          fontSize: 13,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
    );
  }

  Widget _buildConversationDetail(BuildContext context) {
    if (_viewModel.response != null) return _buildResponseCard(context);
    final connection = _viewModel.connection;
    if (connection != null) return _buildConnectionStatus(context);
    return _Surface(
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.lock_outline, size: 38, color: _teal),
            const SizedBox(height: 12),
            Text(
              'Your chats stay yours.',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 6),
            const Text(
              'Choose a conversation or add someone with a QR code.',
              textAlign: TextAlign.center,
              style: TextStyle(color: _muted),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildResponseCard(BuildContext context) {
    final response = _viewModel.response!;
    return _Surface(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Show this response QR to ${_viewModel.connection?.peerEndpoint.username ?? 'the inviter'}',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 8),
          const Text(
            'Ask them to scan this on the device that created the invitation.',
            style: TextStyle(color: _muted, height: 1.5),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 12,
            runSpacing: 12,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                color: Colors.white,
                child: QrImageView(
                  data: response.toQrPayload(),
                  size: 200,
                  semanticsLabel:
                      'INAI mutual response for ${response.endpoint.username}',
                ),
              ),
              OutlinedButton.icon(
                onPressed: _copyResponse,
                icon: const Icon(Icons.copy),
                label: const Text('Copy response QR'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          TextButton.icon(
            onPressed:
                _viewModel.connection == null ||
                    _viewModel.connection!.peerHandshakeReceived
                ? null
                : () => _resetPendingConnection(_viewModel.connection!),
            icon: const Icon(Icons.restart_alt),
            label: const Text('Reset pending attempt'),
          ),
        ],
      ),
    );
  }

  Widget _buildConnectionStatus(BuildContext context) {
    final connection = _viewModel.connection!;
    final established =
        connection.isEstablished && connection.peerHandshakeReceived;
    return _Surface(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          IconButton(
            tooltip: 'Back to conversations',
            onPressed: _viewModel.closeChat,
            icon: const Icon(Icons.arrow_back),
          ),
          const Spacer(),
          Icon(
            established ? Icons.lock_outline : Icons.hourglass_top,
            size: 40,
            color: established ? _teal : _amber,
          ),
          const SizedBox(height: 14),
          Text(
            established
                ? 'Chat with ${connection.peerEndpoint.username}'
                : 'Waiting for ${connection.peerEndpoint.username}',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 6),
          Text(
            established
                ? 'Messages are encrypted on this device before they are stored in your project.'
                : connection.isEstablished
                ? 'Waiting for their first secure reply. Retry sync if it does not arrive.'
                : 'They need to scan your response QR to finish connecting.',
            style: const TextStyle(color: _muted),
          ),
          if (established) ...[
            const SizedBox(height: 18),
            FilledButton.icon(
              onPressed: () => _viewModel.openConnection(connection),
              icon: const Icon(Icons.chat_bubble_outline),
              label: const Text('Open chat'),
            ),
          ] else ...[
            const SizedBox(height: 18),
            FilledButton.tonalIcon(
              onPressed: _viewModel.isConnecting
                  ? null
                  : () => _viewModel.openConnection(connection),
              icon: const Icon(Icons.refresh),
              label: const Text('Retry sync'),
            ),
            TextButton.icon(
              onPressed: _viewModel.isConnecting
                  ? null
                  : () => _resetPendingConnection(connection),
              icon: const Icon(Icons.restart_alt),
              label: const Text('Reset pending attempt'),
            ),
          ],
          const Spacer(),
        ],
      ),
    );
  }
}

enum _InviteEntryMethod { scan, paste }

class _InviteScannerDialog extends StatefulWidget {
  const _InviteScannerDialog();

  @override
  State<_InviteScannerDialog> createState() => _InviteScannerDialogState();
}

class _InviteScannerDialogState extends State<_InviteScannerDialog> {
  bool _handled = false;

  void _onDetect(BarcodeCapture capture) {
    if (_handled) return;
    for (final barcode in capture.barcodes) {
      final value = barcode.rawValue;
      if (value == null || value.isEmpty) continue;
      _handled = true;
      Navigator.of(context).pop(value);
      return;
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Scan an INAI QR'),
      content: SizedBox(
        width: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              height: 250,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: MobileScanner(onDetect: _onDetect, fit: BoxFit.cover),
              ),
            ),
            const SizedBox(height: 14),
            const Text(
              'Scan an invitation QR or the matching response QR.',
              style: TextStyle(color: _muted),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
      ],
    );
  }
}

class _InvitePasteDialog extends StatefulWidget {
  const _InvitePasteDialog();

  @override
  State<_InvitePasteDialog> createState() => _InvitePasteDialogState();
}

class _InvitePasteDialogState extends State<_InvitePasteDialog> {
  final _payloadController = TextEditingController();

  @override
  void dispose() {
    _payloadController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Paste an invite code'),
      content: SizedBox(
        width: 440,
        child: TextField(
          controller: _payloadController,
          minLines: 3,
          maxLines: 5,
          autocorrect: false,
          autofocus: true,
          decoration: const InputDecoration(
            hintText: 'Paste the code copied from INAI',
            border: OutlineInputBorder(),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () {
            final value = _payloadController.text.trim();
            if (value.isNotEmpty) Navigator.pop(context, value);
          },
          child: const Text('Continue'),
        ),
      ],
    );
  }
}

class _PeerChatPanel extends StatelessWidget {
  const _PeerChatPanel({
    required this.connection,
    required this.messages,
    required this.isLoading,
    required this.isSending,
    required this.messageController,
    required this.onBack,
    required this.onSend,
    required this.canResetPending,
    required this.onResetPending,
  });

  final PeerChatConnection connection;
  final List<PeerChatMessage> messages;
  final bool isLoading;
  final bool isSending;
  final TextEditingController messageController;
  final VoidCallback onBack;
  final VoidCallback onSend;
  final bool canResetPending;
  final VoidCallback onResetPending;

  @override
  Widget build(BuildContext context) {
    return _Surface(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              IconButton(
                tooltip: 'Back to connections',
                onPressed: onBack,
                icon: const Icon(Icons.arrow_back),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      connection.peerEndpoint.username,
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    Text(
                      connection.peerHandshakeReceived
                          ? 'End-to-end encrypted'
                          : 'Waiting for the first secure reply',
                      style: const TextStyle(color: _muted),
                    ),
                  ],
                ),
              ),
              const _StatePill(label: 'Encrypted', color: _teal),
            ],
          ),
          const Divider(color: _line),
          if (canResetPending)
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: TextButton.icon(
                onPressed: onResetPending,
                icon: const Icon(Icons.restart_alt),
                label: const Text('Reset pending attempt'),
              ),
            ),
          Expanded(
            child: isLoading && messages.isEmpty
                ? const Center(child: CircularProgressIndicator())
                : messages.isEmpty
                ? const Center(
                    child: Text(
                      'No messages yet. Send a hello to start the conversation.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: _muted),
                    ),
                  )
                : ListView.builder(
                    reverse: true,
                    itemCount: messages.length,
                    itemBuilder: (context, index) {
                      final message = messages[messages.length - index - 1];
                      final mine = message.isMine;
                      return Align(
                        alignment: mine
                            ? AlignmentDirectional.centerEnd
                            : AlignmentDirectional.centerStart,
                        child: Container(
                          constraints: const BoxConstraints(maxWidth: 560),
                          margin: const EdgeInsets.symmetric(vertical: 5),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 10,
                          ),
                          decoration: BoxDecoration(
                            color: mine ? _blue.withValues(alpha: 0.1) : _mist,
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                mine ? 'You' : message.senderName,
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: _muted,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(message.text),
                              const SizedBox(height: 4),
                              Text(
                                TimeOfDay.fromDateTime(
                                  message.createdAt.toLocal(),
                                ).format(context),
                                style: const TextStyle(
                                  fontSize: 11,
                                  color: _muted,
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),
          const SizedBox(height: 10),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: TextField(
                  controller: messageController,
                  minLines: 1,
                  maxLines: 3,
                  maxLength: inaiMessageLimit,
                  onSubmitted: (_) => onSend(),
                  decoration: const InputDecoration(
                    labelText: 'Encrypted message',
                    border: OutlineInputBorder(),
                    counterText: '',
                  ),
                ),
              ),
              const SizedBox(width: 8),
              IconButton.filled(
                tooltip: 'Send message',
                onPressed: isSending ? null : onSend,
                icon: isSending
                    ? const SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.send),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _BuildStatusRow extends StatelessWidget {
  const _BuildStatusRow({
    required this.icon,
    required this.color,
    required this.title,
    required this.detail,
    required this.status,
  });

  final IconData icon;
  final Color color;
  final String title;
  final String detail;
  final String status;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 21, color: color),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(height: 4),
              Text(detail, style: const TextStyle(color: _muted, height: 1.4)),
            ],
          ),
        ),
        const SizedBox(width: 10),
        Text(
          status,
          textAlign: TextAlign.end,
          style: TextStyle(
            color: color,
            fontSize: 12,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }
}

class _Surface extends StatelessWidget {
  const _Surface({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: _line),
      ),
      child: child,
    );
  }
}

class _BrandMark extends StatelessWidget {
  const _BrandMark({this.compact = false});

  final bool compact;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: compact ? 34 : 42,
          height: compact ? 34 : 42,
          decoration: BoxDecoration(
            color: _ink,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Icon(
            Icons.hub_outlined,
            color: Colors.white,
            size: compact ? 19 : 23,
          ),
        ),
        const SizedBox(width: 10),
        Text(
          'INAI',
          style: Theme.of(context).textTheme.titleLarge?.copyWith(
            color: _ink,
            fontWeight: FontWeight.w800,
            letterSpacing: 1.2,
          ),
        ),
      ],
    );
  }
}

class _IconTile extends StatelessWidget {
  const _IconTile({required this.icon, required this.color});

  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 42,
      height: 42,
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(13),
      ),
      child: Icon(icon, color: color, size: 21),
    );
  }
}

class _StatePill extends StatelessWidget {
  const _StatePill({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(40),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: color,
          fontSize: 12,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class _TruthLine extends StatelessWidget {
  const _TruthLine({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, color: _teal, size: 19),
        const SizedBox(width: 10),
        Text(text, style: const TextStyle(color: _ink)),
      ],
    );
  }
}

class _InlineStatus extends StatelessWidget {
  const _InlineStatus({
    required this.icon,
    required this.color,
    required this.text,
  });

  final IconData icon;
  final Color color;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, color: color, size: 18),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            text,
            style: TextStyle(color: color, fontWeight: FontWeight.w600),
          ),
        ),
      ],
    );
  }
}

class _SetupNote extends StatelessWidget {
  const _SetupNote({required this.title, required this.body});

  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFFFF6E5),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFEAD8B4)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: const TextStyle(color: _amber, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 5),
          Text(body, style: const TextStyle(color: _ink, height: 1.45)),
        ],
      ),
    );
  }
}
