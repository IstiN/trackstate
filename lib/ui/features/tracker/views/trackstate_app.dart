import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/foundation.dart' show kIsWeb, listEquals;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/intl.dart';
import '../../../../../data/repositories/browser_local_workspace_repository.dart';
import '../../../../../data/repositories/local_trackstate_repository.dart';
import '../../../../../data/repositories/trackstate_repository.dart';
import '../../../../../data/repositories/trackstate_repository_factory.dart';
import '../../../../../data/providers/trackstate_provider.dart';
import '../../../../../data/services/local_workspace_onboarding_service.dart';
import '../../../../../data/services/trackstate_auth_store.dart';
import '../../../../../data/services/workspace_profile_service.dart';
import '../../../../../domain/models/trackstate_models.dart';
import '../../../../../domain/models/workspace_profile_models.dart';
import '../../../../../l10n/generated/app_localizations.dart';
import '../../../core/trackstate_icons.dart';
import '../../../core/trackstate_theme.dart';
import '../../../core/window_title_bar.dart';
import '../../../../platform/platform_info.dart';
import '../services/attachment_picker.dart';
import '../services/browser_header_controls_flex_container_stub.dart'
    if (dart.library.js_interop) '../services/browser_header_controls_flex_container_web.dart'
    as browser_header_controls_flex_container;
import '../services/browser_focusable_control_stub.dart'
    if (dart.library.js_interop) '../services/browser_focusable_control_web.dart'
    as browser_focusable_control;
import '../services/browser_workspace_switcher_focus_matcher.dart';
import '../services/browser_workspace_switcher_focus_monitor_stub.dart'
    if (dart.library.js_interop) '../services/browser_workspace_switcher_focus_monitor_web.dart'
    as browser_workspace_switcher_focus_monitor;
import '../services/workspace_directory_picker.dart';
import '../view_models/tracker_view_model.dart';
import 'trackstate_app_types.dart';
import 'trackstate_app_helpers.dart';
import 'widgets/message_banner.dart';
import 'widgets/access_callout.dart';
import 'widgets/startup_recovery_view.dart';
import 'widgets/workspace_initialization_view.dart';
import 'widgets/icon_button_surface.dart';
import 'widgets/action_buttons.dart';
import 'widgets/common_widgets.dart';
import 'widgets/ordered_focus_action.dart';
import 'widgets/settings_text_field.dart';
// ignore: unused_import
import 'widgets/settings_editors.dart';
export 'trackstate_app_types.dart';
export 'trackstate_app_helpers.dart';
part 'trackstate_app_widgets_home.dart';
part 'trackstate_app_widgets_shell.dart';
part 'trackstate_app_widgets_workspace.dart';
part 'trackstate_app_widgets_settings.dart';
part 'trackstate_app_widgets_project_admin.dart';
part 'trackstate_app_widgets_issue_detail.dart';
part 'trackstate_app_widgets_dialogs.dart';

class TrackStateApp extends StatefulWidget {
  const TrackStateApp({
    super.key,
    this.repository,
    this.repositoryFactory,
    this.openLocalRepository,
    this.openBrowserLocalRepository = openBrowserLocalWorkspaceRepository,
    this.requestBrowserLocalRepositoryAccess =
        requestBrowserLocalWorkspaceRepositoryAccess,
    this.openHostedRepository,
    this.workspaceProfileService =
        const SharedPreferencesWorkspaceProfileService(),
    this.authStore = const SharedPreferencesTrackStateAuthStore(),
    this.attachmentPicker = pickAttachmentWithFileSelector,
    this.localWorkspaceOnboardingService,
    this.workspaceDirectoryPicker = pickWorkspaceDirectory,
  });
  final TrackStateRepository? repository;
  final TrackStateRepository Function()? repositoryFactory;
  final LocalRepositoryLoader? openLocalRepository;
  final BrowserLocalRepositoryLoader openBrowserLocalRepository;
  final BrowserLocalRepositoryAccessRequester
  requestBrowserLocalRepositoryAccess;
  final HostedRepositoryLoader? openHostedRepository;
  final WorkspaceProfileService workspaceProfileService;
  final TrackStateAuthStore authStore;
  final AttachmentPicker attachmentPicker;
  final LocalWorkspaceOnboardingService? localWorkspaceOnboardingService;
  final WorkspaceDirectoryPicker workspaceDirectoryPicker;
  @override
  State<TrackStateApp> createState() => _TrackStateAppState();
}
typedef _WorkspaceSwitcherScan = ({
  WorkspaceProfilesState workspaceState,
  Set<String> authenticatedWorkspaceIds,
  Map<String, HostedWorkspaceAccessMode> hostedWorkspaceAccessModes,
  Map<String, bool> localWorkspaceAvailability,
  WorkspaceProfile? startupUnavailableLocalWorkspace,
});
typedef _LocalSwitcherProfileScan = ({
  WorkspaceProfilesState workspaceState,
  WorkspaceProfile? startupUnavailableLocalWorkspace,
});
typedef _WorkspaceRestoreOutcome = ({
  bool restored,
  _WorkspaceRestoreFailure? failure,
});
class _TrackStateAppState extends State<TrackStateApp>
    with WidgetsBindingObserver {
  late TrackerViewModel viewModel;
  bool _isCreateIssueVisible = false;
  bool _isDesktopWorkspaceSwitcherVisible = false;
  CreateIssuePrefill? _createIssuePrefill;
  String? _activeLocalGitConfigurationKey;
  String? _pendingLocalGitConfigurationKey;
  bool _workspaceProfilesReady = false;
  bool _showsWorkspaceOnboarding = false;
  WorkspaceProfilesState _workspaceState = const WorkspaceProfilesState();
  Set<String> _authenticatedWorkspaceIds = const <String>{};
  Map<String, HostedWorkspaceAccessMode> _hostedWorkspaceAccessModes =
      const <String, HostedWorkspaceAccessMode>{};
  Map<String, bool> _localWorkspaceAvailability = const <String, bool>{};
  final Map<String, String> _workspaceValidationFailures = <String, String>{};
  List<String>? _desktopWorkspaceSwitcherProfileOrder;
  browser_workspace_switcher_focus_monitor.BrowserViewportScrollSnapshot?
  _desktopWorkspaceSwitcherScrollSnapshot;
  String? _requestedWorkspaceSwitcherRowFocusId;
  int _workspaceSwitcherRowFocusRequestVersion = 0;
  final GlobalKey _workspaceSwitcherTriggerAnchorKey = GlobalKey(
    debugLabel: 'workspace-switcher-trigger-anchor',
  );
  final GlobalKey _workspaceSwitcherOverlayHostKey = GlobalKey(
    debugLabel: 'workspace-switcher-overlay-host',
  );
  final FocusNode _workspaceSwitcherTriggerFocusNode = FocusNode(
    debugLabel: 'workspace-switcher-trigger',
  );
  final FocusNode _desktopSearchFocusNode = FocusNode(
    debugLabel: 'desktop-search',
  );
  final FocusNode _desktopSettingsFocusNode = FocusNode(
    debugLabel: 'desktop-settings',
  );
  final FocusScopeNode _desktopWorkspaceSwitcherFocusScopeNode = FocusScopeNode(
    debugLabel: 'desktop-workspace-switcher',
  );
  browser_workspace_switcher_focus_monitor.BrowserWorkspaceSwitcherFocusMonitorSubscription?
  _desktopWorkspaceSwitcherBrowserFocusMonitor;
  browser_workspace_switcher_focus_monitor.BrowserWorkspaceSwitcherFocusRequest?
  _desktopWorkspaceSwitcherBrowserFocusRequest;
  Timer? _desktopWorkspaceSwitcherBrowserBlurCheckTimer;
  _WorkspaceRestoreFailure? _pendingWorkspaceRestoreFailure;
  bool _isEnsuringCurrentContextWorkspaceMigration = false;
  String? _pendingStartupLocalFallbackWorkspaceId;
  String? _startupHostedFallbackWorkspaceId;
  _HostedRepositoryConfiguration? _lastHostedRepositoryConfiguration;
  bool _isSwitchingStartupHostedFallback = false;
  bool _isPersistingStartupHostedFallbackSelection = false;
  int _deferredStartupLocalWorkspaceRestoreVersion = 0;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _workspaceSwitcherTriggerFocusNode.addListener(
      _handleDesktopWorkspaceSwitcherFocusChange,
    );
    _desktopWorkspaceSwitcherFocusScopeNode.addListener(
      _handleDesktopWorkspaceSwitcherFocusChange,
    );
    viewModel = _createViewModel(autoLoad: false);
    _rememberHostedRepositoryConfiguration(viewModel);
    viewModel.addListener(_handleViewModelChanged);
    unawaited(_initializeWorkspaceProfiles());
  }
  @override
  void didUpdateWidget(covariant TrackStateApp oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.repository == widget.repository &&
        oldWidget.workspaceProfileService == widget.workspaceProfileService) {
      return;
    }
    final previousViewModel = viewModel;
    viewModel = _createViewModel(previous: previousViewModel, autoLoad: false);
    previousViewModel.removeListener(_handleViewModelChanged);
    previousViewModel.dispose();
    viewModel.addListener(_handleViewModelChanged);
    _isCreateIssueVisible = false;
    _createIssuePrefill = null;
    _workspaceProfilesReady = false;
    _showsWorkspaceOnboarding = false;
    _workspaceState = const WorkspaceProfilesState();
    _hostedWorkspaceAccessModes = const <String, HostedWorkspaceAccessMode>{};
    _isDesktopWorkspaceSwitcherVisible = false;
    _pendingStartupLocalFallbackWorkspaceId = null;
    _startupHostedFallbackWorkspaceId = null;
    _isSwitchingStartupHostedFallback = false;
    _isPersistingStartupHostedFallbackSelection = false;
    _requestedWorkspaceSwitcherRowFocusId = null;
    _workspaceSwitcherRowFocusRequestVersion = 0;
    unawaited(_initializeWorkspaceProfiles());
  }
  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _stopDesktopWorkspaceSwitcherBrowserFocusMonitor();
    _cancelDesktopWorkspaceSwitcherBrowserFocusRequest();
    _cancelDesktopWorkspaceSwitcherBrowserBlurCheck();
    _workspaceSwitcherTriggerFocusNode.removeListener(
      _handleDesktopWorkspaceSwitcherFocusChange,
    );
    _desktopWorkspaceSwitcherFocusScopeNode.removeListener(
      _handleDesktopWorkspaceSwitcherFocusChange,
    );
    viewModel.removeListener(_handleViewModelChanged);
    _workspaceSwitcherTriggerFocusNode.dispose();
    _desktopSearchFocusNode.dispose();
    _desktopSettingsFocusNode.dispose();
    _desktopWorkspaceSwitcherFocusScopeNode.dispose();
    viewModel.dispose();
    super.dispose();
  }
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    if (state == AppLifecycleState.resumed) {
      unawaited(viewModel.handleAppResumed());
    }
  }
  void _handleViewModelChanged() {
    if (_shouldEnsureCurrentContextWorkspaceMigration) {
      unawaited(_ensureCurrentContextWorkspaceMigrationIfNeeded());
    }
  }
  bool get _shouldEnsureCurrentContextWorkspaceMigration =>
      !_isEnsuringCurrentContextWorkspaceMigration &&
      widget.repository == null &&
      !_workspaceState.hasProfiles &&
      viewModel.project != null;
  Future<void> _ensureCurrentContextWorkspaceMigrationIfNeeded() async {
    if (!_shouldEnsureCurrentContextWorkspaceMigration) {
      return;
    }
    _isEnsuringCurrentContextWorkspaceMigration = true;
    try {
      await _ensureCurrentContextWorkspaceMigration();
    } finally {
      _isEnsuringCurrentContextWorkspaceMigration = false;
    }
  }
  TrackerViewModel _createViewModel({
    TrackStateRepository? repository,
    TrackerViewModel? previous,
    bool autoLoad = true,
    String? workspaceId,
  }) {
    final nextViewModel = TrackerViewModel(
      repository:
          repository ??
          widget.repository ??
          widget.repositoryFactory?.call() ??
          createTrackStateRepository(),
      workspaceProfileService: widget.workspaceProfileService,
      workspaceId: workspaceId ?? _workspaceState.activeWorkspaceId,
    );
    if (previous != null) {
      nextViewModel.restorePresentationStateFrom(previous);
    }
    if (autoLoad) {
      nextViewModel.load();
    }
    return nextViewModel;
  }
  Future<TrackStateRepository> _openLocalRepository({
    required String repositoryPath,
    required String defaultBranch,
    required String writeBranch,
  }) async {
    final loader = widget.openLocalRepository;
    if (loader != null) {
      return loader(
        repositoryPath: repositoryPath,
        defaultBranch: defaultBranch,
        writeBranch: writeBranch,
      );
    }
    return LocalTrackStateRepository(
      repositoryPath: repositoryPath,
      dataRef: defaultBranch,
      writeBranch: writeBranch,
    );
  }
  Future<TrackStateRepository> _openWorkspaceRepository(
    WorkspaceProfile workspace,
  ) async {
    if (!workspace.isLocal) {
      return _openHostedRepository(
        repository: workspace.target,
        defaultBranch: workspace.defaultBranch,
        writeBranch: workspace.writeBranch,
      );
    }
    if (!kIsWeb) {
      return _openLocalRepository(
        repositoryPath: workspace.target,
        defaultBranch: workspace.defaultBranch,
        writeBranch: workspace.writeBranch,
      );
    }
    final repository = await widget.openBrowserLocalRepository(
      repositoryPath: workspace.target,
      defaultBranch: workspace.defaultBranch,
      writeBranch: workspace.writeBranch,
    );
    if (repository != null) {
      return repository;
    }
    throw StateError(
      'Saved local workspace access is unavailable until the folder is reselected in this browser.',
    );
  }
  Future<_PreparedWorkspaceSwitch?> _prepareBrowserLocalWorkspaceSwitch(
    WorkspaceProfile workspace, {
    required TrackerViewModel previousViewModel,
    bool deferAccessRestore = false,
  }) async {
    return _prepareBrowserLocalWorkspaceSwitchWithLoader(
      workspace,
      previousViewModel: previousViewModel,
      repositoryLoader: widget.openBrowserLocalRepository,
      deferAccessRestore: deferAccessRestore,
    );
  }
  Future<_PreparedWorkspaceSwitch?>
  _prepareBrowserLocalWorkspaceSwitchWithLoader(
    WorkspaceProfile workspace, {
    required TrackerViewModel previousViewModel,
    required BrowserLocalRepositoryLoader repositoryLoader,
    bool deferAccessRestore = false,
  }) async {
    try {
      final repository = await repositoryLoader(
        repositoryPath: workspace.target,
        defaultBranch: workspace.defaultBranch,
        writeBranch: workspace.writeBranch,
      );
      if (repository == null) {
        return null;
      }
      final nextViewModel = _createViewModel(
        repository: repository,
        previous: previousViewModel,
        autoLoad: false,
        workspaceId: workspace.id,
      );
      await nextViewModel.load(deferAccessRestore: deferAccessRestore);
      if (nextViewModel.snapshot == null) {
        final reason = _normalizeWorkspaceFailureReason(nextViewModel.message);
        nextViewModel.dispose();
        _rememberWorkspaceValidationFailure(workspace, reason);
        return null;
      }
      _workspaceValidationFailures.remove(workspace.id);
      return _PreparedWorkspaceSwitch(
        viewModel: nextViewModel,
        workspace: workspace,
        localConfigurationKey:
            '${workspace.target}\n${workspace.defaultBranch}\n${workspace.writeBranch}',
      );
    } on Object catch (error) {
      _rememberWorkspaceValidationFailure(
        workspace,
        _normalizeWorkspaceFailureReason(error),
      );
      return null;
    }
  }
  Future<TrackStateRepository> _openHostedRepository({
    required String repository,
    required String defaultBranch,
    required String writeBranch,
  }) async {
    final loader = widget.openHostedRepository;
    if (loader != null) {
      return loader(
        repository: repository,
        defaultBranch: defaultBranch,
        writeBranch: writeBranch,
      );
    }
    return SetupTrackStateRepository(
      repositoryName: repository,
      sourceRef: writeBranch,
      dataRef: defaultBranch,
    );
  }
  Future<void> _refreshWorkspaceSwitcherState([
    WorkspaceProfilesState? state,
  ]) async {
    final previousWorkspaceState = state ?? _workspaceState;
    var workspaceState = await _syncActiveHostedWorkspaceAccessMode(
      previousWorkspaceState,
    );
    final scan = await _scanWorkspaceSwitcherProfiles(
      workspaceState,
      activeWorkspace: previousWorkspaceState.selectedWorkspace,
    );
    if (!mounted) {
      return;
    }
    _applyWorkspaceSwitcherState(scan, previousState: state);
    if (scan.startupUnavailableLocalWorkspace != null) {
      await _switchStartupUnavailableLocalWorkspaceToHostedFallback(
        scan.startupUnavailableLocalWorkspace!,
      );
    }
  }
  Future<WorkspaceProfilesState> _syncActiveHostedWorkspaceAccessMode(
    WorkspaceProfilesState workspaceState,
  ) async {
    final activeWorkspace = workspaceState.selectedWorkspace;
    if (activeWorkspace == null ||
        !activeWorkspace.isHosted ||
        activeWorkspace.id != viewModel.workspaceId) {
      return workspaceState;
    }
    return _saveHostedAccessModeIfChanged(activeWorkspace, workspaceState);
  }
  Future<WorkspaceProfilesState> _saveHostedAccessModeIfChanged(
    WorkspaceProfile activeWorkspace,
    WorkspaceProfilesState workspaceState,
  ) async {
    final liveAccessMode = _hostedWorkspaceAccessModeForViewModel(viewModel);
    final shouldDeferHostedAccessModePersistence =
        _isPersistingStartupHostedFallbackSelection &&
        activeWorkspace.id == _startupHostedFallbackWorkspaceId;
    if (shouldDeferHostedAccessModePersistence ||
        activeWorkspace.hostedAccessMode == liveAccessMode) {
      return workspaceState;
    }
    return widget.workspaceProfileService.saveHostedAccessMode(
      activeWorkspace.id,
      liveAccessMode,
    );
  }
  Future<_WorkspaceSwitcherScan> _scanWorkspaceSwitcherProfiles(
    WorkspaceProfilesState workspaceState, {
    required WorkspaceProfile? activeWorkspace,
  }) async {
    final authenticatedWorkspaceIds = <String>{};
    final hostedWorkspaceAccessModes = <String, HostedWorkspaceAccessMode>{};
    final localWorkspaceAvailability = <String, bool>{};
    WorkspaceProfile? startupUnavailableLocalWorkspace;
    for (final workspace in workspaceState.profiles) {
      if (workspace.isHosted) {
        await _scanHostedSwitcherProfile(
          workspace,
          authenticatedWorkspaceIds,
          hostedWorkspaceAccessModes,
        );
        continue;
      }
      final entry = await _scanLocalSwitcherProfile(
        workspace,
        workspaceState: workspaceState,
        activeWorkspace: activeWorkspace,
        authenticatedWorkspaceIds: authenticatedWorkspaceIds,
        localWorkspaceAvailability: localWorkspaceAvailability,
      );
      workspaceState = entry.workspaceState;
      startupUnavailableLocalWorkspace =
          entry.startupUnavailableLocalWorkspace ??
          startupUnavailableLocalWorkspace;
    }
    return (
      workspaceState: workspaceState,
      authenticatedWorkspaceIds: authenticatedWorkspaceIds,
      hostedWorkspaceAccessModes: hostedWorkspaceAccessModes,
      localWorkspaceAvailability: localWorkspaceAvailability,
      startupUnavailableLocalWorkspace: startupUnavailableLocalWorkspace,
    );
  }
  Future<void> _scanHostedSwitcherProfile(
    WorkspaceProfile workspace,
    Set<String> authenticatedWorkspaceIds,
    Map<String, HostedWorkspaceAccessMode> hostedWorkspaceAccessModes,
  ) async {
    await _recordWorkspaceAuthentication(workspace, authenticatedWorkspaceIds);
    if (workspace.hostedAccessMode case final accessMode?) {
      hostedWorkspaceAccessModes[workspace.id] = accessMode;
    }
  }
  Future<void> _recordWorkspaceAuthentication(
    WorkspaceProfile workspace,
    Set<String> authenticatedWorkspaceIds,
  ) async {
    final token = await widget.authStore.readToken(workspaceId: workspace.id);
    if (token != null && token.trim().isNotEmpty) {
      authenticatedWorkspaceIds.add(workspace.id);
    }
  }
  Future<_LocalSwitcherProfileScan> _scanLocalSwitcherProfile(
    WorkspaceProfile workspace, {
    required WorkspaceProfilesState workspaceState,
    required WorkspaceProfile? activeWorkspace,
    required Set<String> authenticatedWorkspaceIds,
    required Map<String, bool> localWorkspaceAvailability,
  }) async {
    await _recordWorkspaceAuthentication(workspace, authenticatedWorkspaceIds);
    if (_isActiveTrackedLocalWorkspace(workspace, activeWorkspace)) {
      return _scanActiveLocalSwitcherProfile(
        workspace,
        workspaceState: workspaceState,
        localWorkspaceAvailability: localWorkspaceAvailability,
      );
    }
    if (_isWebActiveLocalWorkspace(workspace, activeWorkspace)) {
      return _scanWebActiveLocalSwitcherProfile(
        workspace,
        workspaceState: workspaceState,
        localWorkspaceAvailability: localWorkspaceAvailability,
      );
    }
    return _scanOtherLocalSwitcherProfile(
      workspace,
      workspaceState: workspaceState,
      activeWorkspace: activeWorkspace,
      localWorkspaceAvailability: localWorkspaceAvailability,
    );
  }
  bool _isActiveTrackedLocalWorkspace(
    WorkspaceProfile workspace,
    WorkspaceProfile? activeWorkspace,
  ) {
    return activeWorkspace != null &&
        activeWorkspace.isLocal &&
        workspace.id == activeWorkspace.id &&
        workspace.id == viewModel.workspaceId;
  }
  bool _isWebActiveLocalWorkspace(
    WorkspaceProfile workspace,
    WorkspaceProfile? activeWorkspace,
  ) {
    return kIsWeb &&
        activeWorkspace?.isLocal == true &&
        workspace.id == activeWorkspace!.id;
  }
  Future<_LocalSwitcherProfileScan> _scanActiveLocalSwitcherProfile(
    WorkspaceProfile workspace, {
    required WorkspaceProfilesState workspaceState,
    required Map<String, bool> localWorkspaceAvailability,
  }) async {
    if (_shouldMarkActiveLocalWorkspaceUnavailableFromSync(workspace)) {
      final nextState = await _saveLocalWorkspaceAvailability(
        workspace.id,
        isAvailable: false,
      );
      localWorkspaceAvailability[workspace.id] = false;
      return (
        workspaceState: nextState,
        startupUnavailableLocalWorkspace: _startupUnavailableLocalWorkspace(
          workspace,
          nextState,
        ),
      );
    }
    localWorkspaceAvailability[workspace.id] = !workspaceState
        .unavailableLocalWorkspaceIds
        .contains(workspace.id);
    return (
      workspaceState: workspaceState,
      startupUnavailableLocalWorkspace: null,
    );
  }
  _LocalSwitcherProfileScan _scanWebActiveLocalSwitcherProfile(
    WorkspaceProfile workspace, {
    required WorkspaceProfilesState workspaceState,
    required Map<String, bool> localWorkspaceAvailability,
  }) {
    localWorkspaceAvailability[workspace.id] = !workspaceState
        .unavailableLocalWorkspaceIds
        .contains(workspace.id);
    return (
      workspaceState: workspaceState,
      startupUnavailableLocalWorkspace: null,
    );
  }
  Future<_LocalSwitcherProfileScan> _scanOtherLocalSwitcherProfile(
    WorkspaceProfile workspace, {
    required WorkspaceProfilesState workspaceState,
    required WorkspaceProfile? activeWorkspace,
    required Map<String, bool> localWorkspaceAvailability,
  }) async {
    if (workspaceState.unavailableLocalWorkspaceIds.contains(workspace.id)) {
      localWorkspaceAvailability[workspace.id] = false;
      return (
        workspaceState: workspaceState,
        startupUnavailableLocalWorkspace:
            _activeStartupUnavailableLocalWorkspace(
              workspace,
              activeWorkspace,
              workspaceState,
            ),
      );
    }
    final isAvailable = await _validateLocalWorkspaceAvailability(workspace);
    var nextState = workspaceState;
    if (!isAvailable) {
      nextState = await _saveLocalWorkspaceAvailability(
        workspace.id,
        isAvailable: false,
      );
    }
    localWorkspaceAvailability[workspace.id] = isAvailable;
    return (
      workspaceState: nextState,
      startupUnavailableLocalWorkspace: isAvailable
          ? null
          : _activeStartupUnavailableLocalWorkspace(
              workspace,
              activeWorkspace,
              nextState,
            ),
    );
  }
  WorkspaceProfile? _activeStartupUnavailableLocalWorkspace(
    WorkspaceProfile workspace,
    WorkspaceProfile? activeWorkspace,
    WorkspaceProfilesState workspaceState,
  ) {
    if (activeWorkspace?.id != workspace.id) {
      return null;
    }
    return _startupUnavailableLocalWorkspace(workspace, workspaceState);
  }
  WorkspaceProfile? _startupUnavailableLocalWorkspace(
    WorkspaceProfile workspace,
    WorkspaceProfilesState workspaceState,
  ) {
    return _shouldSwitchStartupUnavailableLocalWorkspace(
      workspace,
      workspaceState,
    )
        ? workspace
        : null;
  }
  void _applyWorkspaceSwitcherState(
    _WorkspaceSwitcherScan scan, {
    WorkspaceProfilesState? previousState,
  }) {
    final nextActiveWorkspaceId = resolveWorkspaceSwitcherSelectedWorkspaceId(
      currentSelectedWorkspaceId: _startupFallbackSelectedWorkspaceId(
        scan.workspaceState,
      ),
      previousWorkspaces: previousState ?? _workspaceState,
      nextWorkspaces: scan.workspaceState,
    );
    setState(() {
      _workspaceState = scan.workspaceState.copyWith(
        activeWorkspaceId: nextActiveWorkspaceId,
      );
      _authenticatedWorkspaceIds = scan.authenticatedWorkspaceIds;
      _hostedWorkspaceAccessModes = scan.hostedWorkspaceAccessModes;
      _localWorkspaceAvailability = scan.localWorkspaceAvailability;
      _workspaceValidationFailures.removeWhere(
        (workspaceId, _) => !scan.workspaceState.profiles.any(
          (profile) => profile.id == workspaceId,
        ),
      );
    });
  }
  String? _startupFallbackSelectedWorkspaceId(
    WorkspaceProfilesState workspaceState,
  ) {
    final fallbackWorkspaceId = _startupHostedFallbackWorkspaceId;
    if (fallbackWorkspaceId == null ||
        !workspaceState.profiles.any(
          (workspace) => workspace.id == fallbackWorkspaceId,
        )) {
      return _workspaceState.activeWorkspaceId;
    }
    return fallbackWorkspaceId;
  }
  bool _shouldMarkActiveLocalWorkspaceUnavailableFromSync(
    WorkspaceProfile workspace,
  ) {
    if (!workspace.isLocal || !viewModel.usesLocalPersistence) {
      return false;
    }
    final status = viewModel.workspaceSyncStatus;
    final latestError = status.latestError?.trim();
    if (status.health != WorkspaceSyncHealth.attentionNeeded ||
        latestError == null ||
        latestError.isEmpty) {
      return false;
    }
    return !_isUnsupportedActiveLocalStartupAccess(latestError);
  }
  Future<bool> _validateLocalWorkspaceAvailability(
    WorkspaceProfile workspace,
  ) async {
    try {
      final repository = await _openWorkspaceRepository(workspace);
      await repository.loadSnapshot();
      return true;
    } on Object {
      return false;
    }
  }
  Future<bool> _restoreWorkspaceFromSavedState(
    WorkspaceProfilesState state, {
    bool allowFallbackFromActive = true,
    bool deferAccessRestore = false,
    bool preserveActiveLocalSelectionOnUnsupportedAccess = false,
  }) async {
    final outcome = await _restoreFirstAvailableWorkspace(
      _workspaceRestoreCandidates(
        state,
        allowFallbackFromActive: allowFallbackFromActive,
      ),
      state: state,
      activeWorkspaceId: state.activeWorkspaceId,
      deferAccessRestore: deferAccessRestore,
      preserveActiveLocalSelectionOnUnsupportedAccess:
          preserveActiveLocalSelectionOnUnsupportedAccess,
    );
    if (outcome.failure != null) {
      _pendingWorkspaceRestoreFailure = outcome.failure;
    }
    return outcome.restored;
  }
  List<WorkspaceProfile> _workspaceRestoreCandidates(
    WorkspaceProfilesState state, {
    required bool allowFallbackFromActive,
  }) {
    final activeWorkspaceId = state.activeWorkspaceId;
    return [
      if (activeWorkspaceId != null)
        ...state.profiles.where((profile) => profile.id == activeWorkspaceId),
      if (allowFallbackFromActive || activeWorkspaceId == null)
        ...state.profiles.where((profile) => profile.id != activeWorkspaceId),
    ];
  }
  Future<_WorkspaceRestoreOutcome> _restoreFirstAvailableWorkspace(
    List<WorkspaceProfile> candidates, {
    required WorkspaceProfilesState state,
    required String? activeWorkspaceId,
    required bool deferAccessRestore,
    required bool preserveActiveLocalSelectionOnUnsupportedAccess,
  }) async {
    final previousViewModel = viewModel;
    _WorkspaceRestoreFailure? lastFailure;
    for (final workspace in candidates) {
      final outcome = await _attemptWorkspaceRestore(
        workspace,
        state: state,
        activeWorkspaceId: activeWorkspaceId,
        deferAccessRestore: deferAccessRestore,
        preserveActiveLocalSelectionOnUnsupportedAccess:
            preserveActiveLocalSelectionOnUnsupportedAccess,
        previousFailure: lastFailure,
        previousViewModel: previousViewModel,
      );
      if (outcome.restored) {
        return (restored: true, failure: null);
      }
      lastFailure = outcome.failure ?? lastFailure;
    }
    return (restored: false, failure: lastFailure);
  }
  _WorkspaceRestoreFailure _restoreBlockedFailure(WorkspaceProfile workspace) {
    return _WorkspaceRestoreFailure(
      workspaceName: workspace.displayName,
      reason: _workspaceValidationFailureReason(workspace),
    );
  }
  Future<_WorkspaceRestoreOutcome> _attemptWorkspaceRestore(
    WorkspaceProfile workspace, {
    required WorkspaceProfilesState state,
    required String? activeWorkspaceId,
    required bool deferAccessRestore,
    required bool preserveActiveLocalSelectionOnUnsupportedAccess,
    required _WorkspaceRestoreFailure? previousFailure,
    required TrackerViewModel previousViewModel,
  }) async {
    if (_shouldBlockAutomaticRestore(state, workspace)) {
      return (restored: false, failure: _restoreBlockedFailure(workspace));
    }
    final prepared = await _prepareWorkspaceSwitch(
      workspace,
      previousViewModel: previousViewModel,
      showFailureMessage: false,
      preserveActiveLocalSelectionOnUnsupportedAccess:
          preserveActiveLocalSelectionOnUnsupportedAccess &&
          workspace.id == activeWorkspaceId,
      preserveActiveLocalSelectionOnStartupFailure:
          workspace.id == activeWorkspaceId && workspace.isLocal,
      deferAccessRestore: deferAccessRestore,
    );
    if (prepared == null) {
      return (restored: false, failure: _restoreBlockedFailure(workspace));
    }
    return _commitRestoredWorkspace(
      workspace,
      prepared,
      activeWorkspaceId: activeWorkspaceId,
      deferAccessRestore: deferAccessRestore,
      lastFailure: previousFailure,
      previousViewModel: previousViewModel,
    );
  }
  Future<_WorkspaceRestoreOutcome> _commitRestoredWorkspace(
    WorkspaceProfile workspace,
    _PreparedWorkspaceSwitch prepared, {
    required String? activeWorkspaceId,
    required bool deferAccessRestore,
    required _WorkspaceRestoreFailure? lastFailure,
    required TrackerViewModel previousViewModel,
  }) async {
    final restoredWorkspaceId = prepared.workspace?.id ?? workspace.id;
    if (_preservesActiveLocalSelectionWithHostedShell(
      workspace,
      activeWorkspaceId: activeWorkspaceId,
      prepared: prepared,
      restoredWorkspaceId: restoredWorkspaceId,
    )) {
      return (
        restored: await _commitPreservedActiveLocalSelection(
          workspace,
          prepared,
          restoredWorkspaceId,
          markUnavailable: !prepared.preserveActiveLocalAvailability,
          lastFailure: lastFailure,
          previousViewModel: previousViewModel,
        ),
        failure: null,
      );
    }
    if (deferAccessRestore &&
        _restoredHostedShellForLocalWorkspace(
          workspace,
          prepared: prepared,
          restoredWorkspaceId: restoredWorkspaceId,
        )) {
      return (
        restored: await _commitStartupHostedFallbackBeforePersistence(
          workspace,
          prepared,
          restoredWorkspaceId,
          lastFailure: lastFailure,
          previousViewModel: previousViewModel,
        ),
        failure: null,
      );
    }
    return (
      restored: await _commitSelectedWorkspaceRestore(
        prepared,
        restoredWorkspaceId,
        lastFailure: lastFailure,
        previousViewModel: previousViewModel,
      ),
      failure: null,
    );
  }
  bool _restoredHostedShellForLocalWorkspace(
    WorkspaceProfile workspace, {
    required _PreparedWorkspaceSwitch prepared,
    required String restoredWorkspaceId,
  }) {
    return kIsWeb &&
        workspace.isLocal &&
        _switchedToHostedShell(
          workspace,
          prepared: prepared,
          restoredWorkspaceId: restoredWorkspaceId,
        );
  }
  bool _switchedToHostedShell(
    WorkspaceProfile workspace, {
    required _PreparedWorkspaceSwitch prepared,
    required String restoredWorkspaceId,
  }) {
    return prepared.workspace?.isHosted == true &&
        restoredWorkspaceId != workspace.id;
  }
  bool _preservesActiveLocalSelectionWithHostedShell(
    WorkspaceProfile workspace, {
    required String? activeWorkspaceId,
    required _PreparedWorkspaceSwitch prepared,
    required String restoredWorkspaceId,
  }) {
    return _restoredHostedShellForLocalWorkspace(
          workspace,
          prepared: prepared,
          restoredWorkspaceId: restoredWorkspaceId,
        ) &&
        workspace.id == activeWorkspaceId;
  }
  Future<bool> _commitPreservedActiveLocalSelection(
    WorkspaceProfile workspace,
    _PreparedWorkspaceSwitch prepared,
    String restoredWorkspaceId, {
    required bool markUnavailable,
    required _WorkspaceRestoreFailure? lastFailure,
    required TrackerViewModel previousViewModel,
  }) async {
    _clearPendingStartupLocalFallbackSelection();
    return _commitLocalSelectionHostedFallback(
      workspace,
      prepared,
      restoredWorkspaceId,
      markUnavailable: markUnavailable,
      lastFailure: lastFailure,
      previousViewModel: previousViewModel,
    );
  }
  void _clearPendingStartupLocalFallbackSelection() {
    _pendingStartupLocalFallbackWorkspaceId = null;
    _pendingWorkspaceRestoreFailure = null;
  }
  Future<bool> _commitLocalSelectionHostedFallback(
    WorkspaceProfile workspace,
    _PreparedWorkspaceSwitch prepared,
    String restoredWorkspaceId, {
    required bool markUnavailable,
    required _WorkspaceRestoreFailure? lastFailure,
    required TrackerViewModel previousViewModel,
  }) async {
    final optimisticState = _hostedFallbackOptimisticState(
      activeWorkspaceId: workspace.id,
      hostedWorkspaceId: restoredWorkspaceId,
      unavailableWorkspaceId: workspace.id,
      hostedAccessMode: _hostedWorkspaceAccessModeForViewModel(
        prepared.viewModel,
      ),
      markUnavailable: markUnavailable,
    );
    _showWorkspaceRestoreSkippedMessage(lastFailure, prepared.viewModel);
    await _commitPreparedWorkspaceSwitch(
      prepared,
      previousViewModel: previousViewModel,
      workspaceState: optimisticState,
    );
    var preservedState = await widget.workspaceProfileService.loadState();
    preservedState = preservedState.copyWith(
      activeWorkspaceId: workspace.id,
      unavailableLocalWorkspaceIds: _withLocalWorkspaceMarkedUnavailable(
        preservedState.unavailableLocalWorkspaceIds,
        workspace.id,
        markUnavailable: markUnavailable,
      ),
    );
    preservedState =
        await _persistPreparedHostedWorkspaceState(
          prepared,
          workspaceState: preservedState,
          preserveActiveSelection: true,
        ) ??
        preservedState;
    if (!mounted) {
      return true;
    }
    setState(() {
      _workspaceState = preservedState;
    });
    await _refreshWorkspaceSwitcherState(preservedState);
    return true;
  }
  WorkspaceProfilesState _hostedFallbackOptimisticState({
    required String activeWorkspaceId,
    required String hostedWorkspaceId,
    required String unavailableWorkspaceId,
    required HostedWorkspaceAccessMode hostedAccessMode,
    required bool markUnavailable,
  }) {
    return _workspaceState.copyWith(
      profiles: _profilesWithHostedAccessMode(
        hostedWorkspaceId,
        hostedAccessMode,
      ),
      activeWorkspaceId: activeWorkspaceId,
      unavailableLocalWorkspaceIds: _withLocalWorkspaceMarkedUnavailable(
        _workspaceState.unavailableLocalWorkspaceIds,
        unavailableWorkspaceId,
        markUnavailable: markUnavailable,
      ),
    );
  }
  List<WorkspaceProfile> _profilesWithHostedAccessMode(
    String hostedWorkspaceId,
    HostedWorkspaceAccessMode hostedAccessMode,
  ) {
    return [
      for (final profile in _workspaceState.profiles)
        if (_isHostedProfileWithId(profile, hostedWorkspaceId))
          profile.copyWith(hostedAccessMode: hostedAccessMode)
        else
          profile,
    ];
  }
  bool _isHostedProfileWithId(WorkspaceProfile profile, String workspaceId) {
    return profile.id == workspaceId && profile.isHosted;
  }
  Set<String> _withLocalWorkspaceMarkedUnavailable(
    Set<String> unavailableLocalWorkspaceIds,
    String workspaceId, {
    required bool markUnavailable,
  }) {
    return markUnavailable
        ? {...unavailableLocalWorkspaceIds, workspaceId}
        : unavailableLocalWorkspaceIds.difference({workspaceId});
  }
  void _showWorkspaceRestoreSkippedMessage(
    _WorkspaceRestoreFailure? failure,
    TrackerViewModel targetViewModel,
  ) {
    if (failure == null) {
      return;
    }
    targetViewModel.showMessage(
      TrackerMessage.workspaceRestoreSkipped(
        workspaceName: failure.workspaceName,
        reason: failure.reason,
      ),
    );
  }
  Future<bool> _commitStartupHostedFallbackBeforePersistence(
    WorkspaceProfile workspace,
    _PreparedWorkspaceSwitch prepared,
    String restoredWorkspaceId, {
    required _WorkspaceRestoreFailure? lastFailure,
    required TrackerViewModel previousViewModel,
  }) async {
    final optimisticState = _hostedFallbackOptimisticState(
      activeWorkspaceId: restoredWorkspaceId,
      hostedWorkspaceId: restoredWorkspaceId,
      unavailableWorkspaceId: workspace.id,
      hostedAccessMode: _hostedWorkspaceAccessModeForViewModel(
        prepared.viewModel,
      ),
      markUnavailable: true,
    );
    _startupHostedFallbackWorkspaceId = restoredWorkspaceId;
    _isPersistingStartupHostedFallbackSelection = true;
    _clearPendingStartupLocalFallbackSelection();
    _showWorkspaceRestoreSkippedMessage(lastFailure, prepared.viewModel);
    try {
      await _commitPreparedWorkspaceSwitch(
        prepared,
        previousViewModel: previousViewModel,
        workspaceState: optimisticState,
      );
      var selectedState = await widget.workspaceProfileService
          .selectProfile(restoredWorkspaceId);
      selectedState =
          await _persistPreparedHostedWorkspaceState(
            prepared,
            workspaceState: selectedState,
          ) ??
          selectedState;
      if (!mounted) {
        return true;
      }
      setState(() {
        _workspaceState = selectedState;
      });
      await _refreshWorkspaceSwitcherState(selectedState);
    } finally {
      _finishStartupHostedFallbackPersistence(restoredWorkspaceId);
    }
    return true;
  }
  void _finishStartupHostedFallbackPersistence(String restoredWorkspaceId) {
    _isPersistingStartupHostedFallbackSelection = false;
    if (viewModel.workspaceId == restoredWorkspaceId) {
      _startupHostedFallbackWorkspaceId = null;
    }
  }
  Future<bool> _commitSelectedWorkspaceRestore(
    _PreparedWorkspaceSwitch prepared,
    String restoredWorkspaceId, {
    required _WorkspaceRestoreFailure? lastFailure,
    required TrackerViewModel previousViewModel,
  }) async {
    var selectedState = await widget.workspaceProfileService.selectProfile(
      restoredWorkspaceId,
    );
    selectedState =
        await _persistPreparedHostedWorkspaceState(
          prepared,
          workspaceState: selectedState,
        ) ??
        selectedState;
    _pendingWorkspaceRestoreFailure = null;
    _showWorkspaceRestoreSkippedMessage(lastFailure, prepared.viewModel);
    await _commitPreparedWorkspaceSwitch(
      prepared,
      previousViewModel: previousViewModel,
      workspaceState: selectedState,
    );
    return true;
  }
  bool _shouldBlockAutomaticRestore(
    WorkspaceProfilesState state,
    WorkspaceProfile workspace,
  ) {
    if (kIsWeb &&
        widget.repository == null &&
        workspace.id == state.activeWorkspaceId) {
      return false;
    }
    return workspace.isLocal &&
        state.unavailableLocalWorkspaceIds.contains(workspace.id);
  }
  bool _shouldDeferAccessRestoreForWorkspace(WorkspaceProfile workspace) {
    return kIsWeb && workspace.isHosted;
  }
  Future<WorkspaceProfilesState?> _persistPreparedHostedWorkspaceState(
    _PreparedWorkspaceSwitch prepared, {
    WorkspaceProfilesState? workspaceState,
    bool preserveActiveSelection = false,
  }) async {
    if (widget.repository != null) {
      return workspaceState;
    }
    final workspace = prepared.workspace;
    if (workspace == null || !workspace.isHosted) {
      return workspaceState;
    }
    var nextState = workspaceState;
    nextState ??= await widget.workspaceProfileService.loadState();
    if (!preserveActiveSelection &&
        nextState.activeWorkspaceId != workspace.id) {
      nextState = await widget.workspaceProfileService.selectProfile(
        workspace.id,
      );
    }
    final activeWorkspace = nextState.activeWorkspace;
    final accessMode = _hostedWorkspaceAccessModeForViewModel(
      prepared.viewModel,
    );
    if (activeWorkspace?.hostedAccessMode != accessMode) {
      nextState = await widget.workspaceProfileService.saveHostedAccessMode(
        workspace.id,
        accessMode,
      );
    }
    return nextState;
  }
  Future<WorkspaceProfile?> _resolvePreservedLocalHostedFallbackWorkspace({
    bool requireAuthenticatedWorkspace = false,
  }) async {
    final hostedWorkspaces = _hostedWorkspaceProfiles();
    if (hostedWorkspaces.isEmpty) {
      return null;
    }
    return _resolveAvailableHostedFallbackWorkspace(
      hostedWorkspaces,
      requireAuthenticatedWorkspace: requireAuthenticatedWorkspace,
    );
  }
  List<WorkspaceProfile> _hostedWorkspaceProfiles() {
    return _workspaceState.profiles
        .where((workspace) => workspace.isHosted)
        .toList(growable: false);
  }
  Future<WorkspaceProfile?> _resolveAvailableHostedFallbackWorkspace(
    List<WorkspaceProfile> hostedWorkspaces, {
    required bool requireAuthenticatedWorkspace,
  }) async {
    final authenticatedWorkspace = await _firstAuthenticatedHostedWorkspace(
      hostedWorkspaces,
    );
    if (authenticatedWorkspace != null) {
      return authenticatedWorkspace;
    }
    if (requireAuthenticatedWorkspace) {
      return null;
    }
    return hostedWorkspaces.first;
  }
  Future<WorkspaceProfile?> _firstAuthenticatedHostedWorkspace(
    List<WorkspaceProfile> hostedWorkspaces,
  ) async {
    for (final workspace in hostedWorkspaces) {
      if (await _hasAuthenticatedHostedWorkspace(workspace)) {
        return workspace;
      }
    }
    return null;
  }
  Future<bool> _hasAuthenticatedHostedWorkspace(
    WorkspaceProfile workspace,
  ) async {
    final token = await widget.authStore.readToken(
      repository: workspace.target,
      workspaceId: workspace.id,
    );
    return token != null && token.trim().isNotEmpty;
  }
  Future<_PreparedWorkspaceSwitch?> _preparePreservedLocalHostedFallbackSwitch(
    TrackerViewModel previousViewModel, {
    required bool deferAccessRestore,
    bool requireAuthenticatedWorkspace = false,
  }) async {
    final fallbackWorkspace =
        await _resolvePreservedLocalHostedFallbackWorkspace(
          requireAuthenticatedWorkspace: requireAuthenticatedWorkspace,
        );
    if (fallbackWorkspace == null) {
      return null;
    }
    try {
      return await _loadHostedFallbackViewModel(
        fallbackWorkspace,
        previousViewModel,
        deferAccessRestore: deferAccessRestore,
      );
    } on Object catch (error) {
      _rememberWorkspaceValidationFailure(
        fallbackWorkspace,
        _normalizeWorkspaceFailureReason(error),
      );
      return null;
    }
  }
  Future<_PreparedWorkspaceSwitch?> _loadHostedFallbackViewModel(
    WorkspaceProfile fallbackWorkspace,
    TrackerViewModel previousViewModel, {
    required bool deferAccessRestore,
  }) async {
    final repository = await _openWorkspaceRepository(fallbackWorkspace);
    final fallbackViewModel = _createViewModel(
      repository: repository,
      previous: previousViewModel,
      autoLoad: false,
      workspaceId: fallbackWorkspace.id,
    );
    await _awaitStartupLoadWithHostedFallback(
      fallbackViewModel,
      loadFuture: fallbackViewModel.load(
        deferAccessRestore: deferAccessRestore,
      ),
      allowHostedFallback: deferAccessRestore && kIsWeb,
      waitForLoadAfterHostedFallback: false,
    );
    if (fallbackViewModel.snapshot == null) {
      final reason = _normalizeWorkspaceFailureReason(fallbackViewModel.message);
      fallbackViewModel.dispose();
      _rememberWorkspaceValidationFailure(fallbackWorkspace, reason);
      return null;
    }
    return _PreparedWorkspaceSwitch(
      viewModel: fallbackViewModel,
      workspace: fallbackWorkspace,
      localConfigurationKey: null,
    );
  }
  Future<void> _awaitStartupLoadWithHostedFallback(
    TrackerViewModel model, {
    required Future<void> loadFuture,
    required bool allowHostedFallback,
    bool waitForLoadAfterHostedFallback = true,
  }) async {
    if (!allowHostedFallback) {
      await loadFuture;
      return;
    }
    unawaited(loadFuture);
    await Future<void>.microtask(() {});
    final publishedFallback = await model.publishHostedStartupFallbackShell();
    if (publishedFallback && !waitForLoadAfterHostedFallback) {
      return;
    }
    await loadFuture;
  }
  Future<_PreparedWorkspaceSwitch?> _prepareWorkspaceSwitch(
    WorkspaceProfile workspace, {
    required TrackerViewModel previousViewModel,
    required bool showFailureMessage,
    bool preserveActiveLocalSelectionOnUnsupportedAccess = false,
    bool preserveActiveLocalSelectionOnStartupFailure = false,
    bool deferAccessRestore = false,
  }) async {
    try {
      final repository = await _openWorkspaceRepositoryForSwitch(
        workspace,
        preserveActiveLocalSelectionOnStartupFailure:
            preserveActiveLocalSelectionOnStartupFailure,
      );
      final nextViewModel = _createViewModel(
        repository: repository,
        previous: previousViewModel,
        autoLoad: false,
        workspaceId: workspace.id,
      );
      await nextViewModel.load(deferAccessRestore: deferAccessRestore);
      if (nextViewModel.snapshot != null) {
        return _preparedSwitchForWorkspace(workspace, nextViewModel);
      }
      final reason = _normalizeWorkspaceFailureReason(nextViewModel.message);
      nextViewModel.dispose();
      return _handleWorkspaceSwitchFailure(
        workspace,
        reason,
        previousViewModel: previousViewModel,
        showFailureMessage: showFailureMessage,
        preserveActiveLocalSelectionOnUnsupportedAccess:
            preserveActiveLocalSelectionOnUnsupportedAccess,
        preserveActiveLocalSelectionOnStartupFailure:
            preserveActiveLocalSelectionOnStartupFailure,
        deferAccessRestore: deferAccessRestore,
      );
    } on Object catch (error) {
      return _handleWorkspaceSwitchFailure(
        workspace,
        _normalizeWorkspaceFailureReason(error),
        previousViewModel: previousViewModel,
        showFailureMessage: showFailureMessage,
        preserveActiveLocalSelectionOnUnsupportedAccess:
            preserveActiveLocalSelectionOnUnsupportedAccess,
        preserveActiveLocalSelectionOnStartupFailure:
            preserveActiveLocalSelectionOnStartupFailure,
        deferAccessRestore: deferAccessRestore,
      );
    }
  }
  Future<TrackStateRepository> _openWorkspaceRepositoryForSwitch(
    WorkspaceProfile workspace, {
    required bool preserveActiveLocalSelectionOnStartupFailure,
  }) {
    final repositoryOpen = _openWorkspaceRepository(workspace);
    if (!preserveActiveLocalSelectionOnStartupFailure ||
        !workspace.isLocal ||
        !kIsWeb) {
      return repositoryOpen;
    }
    return repositoryOpen.timeout(
      const Duration(seconds: 2),
      onTimeout: () => throw StateError(
        'Saved local workspace access is unavailable until the folder is reselected in this browser.',
      ),
    );
  }
  _PreparedWorkspaceSwitch _preparedSwitchForWorkspace(
    WorkspaceProfile workspace,
    TrackerViewModel nextViewModel,
  ) {
    _workspaceValidationFailures.remove(workspace.id);
    return _PreparedWorkspaceSwitch(
      viewModel: nextViewModel,
      workspace: workspace,
      localConfigurationKey: workspace.isLocal
          ? '${workspace.target}\n${workspace.defaultBranch}\n${workspace.writeBranch}'
          : null,
    );
  }
  Future<_PreparedWorkspaceSwitch?> _handleWorkspaceSwitchFailure(
    WorkspaceProfile workspace,
    String reason, {
    required TrackerViewModel previousViewModel,
    required bool showFailureMessage,
    required bool preserveActiveLocalSelectionOnUnsupportedAccess,
    required bool preserveActiveLocalSelectionOnStartupFailure,
    required bool deferAccessRestore,
  }) async {
    if (_shouldPreserveStartupLocalSelection(
      workspace,
      preserveActiveLocalSelectionOnStartupFailure:
          preserveActiveLocalSelectionOnStartupFailure,
    )) {
      return _handleLocalWorkspaceSwitchFailure(
        workspace,
        reason,
        previousViewModel: previousViewModel,
        deferAccessRestore: deferAccessRestore,
        preserveActiveLocalSelectionOnUnsupportedAccess:
            preserveActiveLocalSelectionOnUnsupportedAccess,
      );
    }
    _rememberWorkspaceValidationFailure(workspace, reason);
    if (showFailureMessage) {
      previousViewModel.showMessage(
        TrackerMessage.workspaceSwitchFailed(
          workspaceName: workspace.displayName,
          reason: reason,
        ),
      );
    }
    return null;
  }
  bool _shouldPreserveStartupLocalSelection(
    WorkspaceProfile workspace, {
    required bool preserveActiveLocalSelectionOnStartupFailure,
  }) {
    return preserveActiveLocalSelectionOnStartupFailure && workspace.isLocal;
  }
  Future<_PreparedWorkspaceSwitch?> _handleLocalWorkspaceSwitchFailure(
    WorkspaceProfile workspace,
    String reason, {
    required TrackerViewModel previousViewModel,
    required bool deferAccessRestore,
    required bool preserveActiveLocalSelectionOnUnsupportedAccess,
  }) async {
    final preserved = await _retryPreservedLocalWorkspaceSelection(
      workspace,
      previousViewModel: previousViewModel,
      reason: reason,
      deferAccessRestore: deferAccessRestore,
    );
    if (preserved != null) {
      return preserved;
    }
    return _handleLocalWorkspaceSwitchFailureWithoutRetry(
      workspace,
      reason,
      previousViewModel: previousViewModel,
      deferAccessRestore: deferAccessRestore,
      preserveActiveLocalSelectionOnUnsupportedAccess:
          preserveActiveLocalSelectionOnUnsupportedAccess,
    );
  }
  Future<_PreparedWorkspaceSwitch?> _retryPreservedLocalWorkspaceSelection(
    WorkspaceProfile workspace, {
    required TrackerViewModel previousViewModel,
    required String reason,
    required bool deferAccessRestore,
  }) async {
    if (!_shouldRetryLocalWorkspacePreservationOnWeb(reason)) {
      return null;
    }
    final preserved = await _preserveActiveLocalWorkspaceSelection(
      workspace,
      previousViewModel,
      deferAccessRestore: deferAccessRestore,
      requireAuthenticatedHostedFallback: false,
    );
    if (preserved == null) {
      return null;
    }
    _scheduleDeferredStartupLocalWorkspaceRestore(workspace);
    return preserved;
  }
  bool _shouldRetryLocalWorkspacePreservationOnWeb(String reason) {
    return kIsWeb && _shouldRetryActiveLocalWorkspaceRevalidation(reason);
  }
  Future<_PreparedWorkspaceSwitch?>
  _handleLocalWorkspaceSwitchFailureWithoutRetry(
    WorkspaceProfile workspace,
    String reason, {
    required TrackerViewModel previousViewModel,
    required bool deferAccessRestore,
    required bool preserveActiveLocalSelectionOnUnsupportedAccess,
  }) async {
    final requiresBrowserReselection =
        _requiresBrowserLocalWorkspaceReselection(reason);
    if (_shouldPreserveLocalSelectionOnFailure(
      reason,
      preserveActiveLocalSelectionOnUnsupportedAccess:
          preserveActiveLocalSelectionOnUnsupportedAccess,
    )) {
      return _preserveActiveLocalWorkspaceSelection(
        workspace,
        previousViewModel,
        deferAccessRestore: deferAccessRestore,
        markUnavailable: requiresBrowserReselection,
        requireAuthenticatedHostedFallback: true,
      );
    }
    _rememberWorkspaceValidationFailure(workspace, reason);
    await _saveLocalWorkspaceAvailability(workspace.id, isAvailable: false);
    return null;
  }
  bool _shouldPreserveLocalSelectionOnFailure(
    String reason, {
    required bool preserveActiveLocalSelectionOnUnsupportedAccess,
  }) {
    if (!preserveActiveLocalSelectionOnUnsupportedAccess) {
      return false;
    }
    return _requiresBrowserLocalWorkspaceReselection(reason) ||
        _isUnsupportedActiveLocalStartupAccess(reason);
  }
  Future<_PreparedWorkspaceSwitch?> _preserveActiveLocalWorkspaceSelection(
    WorkspaceProfile workspace,
    TrackerViewModel previousViewModel, {
    bool deferAccessRestore = false,
    bool markUnavailable = false,
    bool requireAuthenticatedHostedFallback = false,
  }) async {
    final hostedFallbackSwitch =
        await _preparePreservedLocalHostedFallbackSwitch(
          previousViewModel,
          deferAccessRestore: deferAccessRestore,
          requireAuthenticatedWorkspace: requireAuthenticatedHostedFallback,
        );
    if (hostedFallbackSwitch != null) {
      return _preservedLocalSelectionWithHostedFallback(
        hostedFallbackSwitch,
        workspace,
        markUnavailable: markUnavailable,
      );
    }
    if (requireAuthenticatedHostedFallback) {
      return null;
    }
    return _preserveLocalSelectionWithViewModel(
      workspace,
      previousViewModel,
      deferAccessRestore: deferAccessRestore,
      markUnavailable: markUnavailable,
    );
  }
  Future<_PreparedWorkspaceSwitch> _preservedLocalSelectionWithHostedFallback(
    _PreparedWorkspaceSwitch hostedFallbackSwitch,
    WorkspaceProfile workspace, {
    required bool markUnavailable,
  }) async {
    await _applyLocalWorkspacePreservationState(
      workspace,
      markUnavailable: markUnavailable,
    );
    return _PreparedWorkspaceSwitch(
      viewModel: hostedFallbackSwitch.viewModel,
      workspace: hostedFallbackSwitch.workspace,
      localConfigurationKey: hostedFallbackSwitch.localConfigurationKey,
      preserveActiveLocalAvailability: !markUnavailable,
    );
  }
  Future<_PreparedWorkspaceSwitch> _preserveLocalSelectionWithViewModel(
    WorkspaceProfile workspace,
    TrackerViewModel previousViewModel, {
    required bool deferAccessRestore,
    required bool markUnavailable,
  }) async {
    final preservedViewModel = await _restoreLocalWorkspaceSelectionViewModel(
      workspace,
      previousViewModel,
      deferAccessRestore: deferAccessRestore,
    );
    await _applyLocalWorkspacePreservationState(
      workspace,
      markUnavailable: markUnavailable,
    );
    return _PreparedWorkspaceSwitch(
      viewModel: preservedViewModel,
      workspace: workspace,
      localConfigurationKey: null,
    );
  }
  Future<void> _applyLocalWorkspacePreservationState(
    WorkspaceProfile workspace, {
    required bool markUnavailable,
  }) async {
    if (markUnavailable) {
      await _saveLocalWorkspaceAvailability(workspace.id, isAvailable: false);
    } else {
      _workspaceValidationFailures.remove(workspace.id);
    }
  }
  Future<TrackerViewModel> _restoreLocalWorkspaceSelectionViewModel(
    WorkspaceProfile workspace,
    TrackerViewModel previousViewModel, {
    required bool deferAccessRestore,
  }) async {
    previousViewModel.updateWorkspaceScope(workspace.id);
    if (previousViewModel.snapshot == null) {
      await _loadViewModelForLocalWorkspaceSelection(
        previousViewModel,
        deferAccessRestore: deferAccessRestore,
      );
    }
    return _reloadLocalWorkspaceSelectionViewModel(
      workspace,
      previousViewModel,
      deferAccessRestore: deferAccessRestore,
    );
  }
  Future<TrackerViewModel> _reloadLocalWorkspaceSelectionViewModel(
    WorkspaceProfile workspace,
    TrackerViewModel previousViewModel, {
    required bool deferAccessRestore,
  }) async {
    final preservedViewModel = _viewModelForLocalWorkspaceSelection(
      workspace,
      previousViewModel,
    );
    if (identical(preservedViewModel, previousViewModel) ||
        preservedViewModel.snapshot != null) {
      return preservedViewModel;
    }
    await _loadViewModelForLocalWorkspaceSelection(
      preservedViewModel,
      deferAccessRestore: deferAccessRestore,
    );
    return preservedViewModel;
  }
  TrackerViewModel _viewModelForLocalWorkspaceSelection(
    WorkspaceProfile workspace,
    TrackerViewModel previousViewModel,
  ) {
    return previousViewModel.workspaceId == workspace.id
        ? previousViewModel
        : _createViewModel(
            repository: previousViewModel.repository,
            previous: previousViewModel,
            autoLoad: false,
            workspaceId: workspace.id,
          );
  }
  Future<void> _loadViewModelForLocalWorkspaceSelection(
    TrackerViewModel model, {
    required bool deferAccessRestore,
  }) async {
    if (deferAccessRestore && kIsWeb) {
      unawaited(model.load(deferAccessRestore: deferAccessRestore));
    } else {
      await model.load(deferAccessRestore: deferAccessRestore);
    }
  }
  bool _shouldSwitchStartupUnavailableLocalWorkspace(
    WorkspaceProfile workspace,
    WorkspaceProfilesState workspaceState,
  ) {
    return _isStartupLocalFallbackPending(workspace) &&
        _hasHostedWorkspaceProfile(workspaceState);
  }
  bool _isStartupLocalFallbackPending(WorkspaceProfile workspace) {
    return _isWebWorkspaceStartupSwitch() &&
        _isStartupFallbackPendingFor(workspace);
  }
  bool _isWebWorkspaceStartupSwitch() {
    return kIsWeb && widget.repository == null;
  }
  bool _isStartupFallbackPendingFor(WorkspaceProfile workspace) {
    return !_isSwitchingStartupHostedFallback &&
        _pendingStartupLocalFallbackWorkspaceId == workspace.id;
  }
  bool _hasHostedWorkspaceProfile(WorkspaceProfilesState workspaceState) {
    return workspaceState.profiles.any((profile) => profile.isHosted);
  }
  Future<void> _switchStartupUnavailableLocalWorkspaceToHostedFallback(
    WorkspaceProfile workspace,
  ) async {
    if (_isSwitchingStartupHostedFallback) {
      return;
    }
    _isSwitchingStartupHostedFallback = true;
    try {
      await _commitStartupUnavailableLocalFallbackSwitch(workspace);
    } finally {
      _finishStartupUnavailableLocalFallbackSwitch(workspace);
    }
  }
  Future<void> _commitStartupUnavailableLocalFallbackSwitch(
    WorkspaceProfile workspace,
  ) async {
    final previousViewModel = viewModel;
    final prepared = await _preparePreservedLocalHostedFallbackSwitch(
      previousViewModel,
      deferAccessRestore: true,
      requireAuthenticatedWorkspace: true,
    );
    final fallbackWorkspace = prepared?.workspace;
    if (fallbackWorkspace == null || !mounted) {
      _pendingStartupLocalFallbackWorkspaceId = null;
      return;
    }
    _pendingStartupLocalFallbackWorkspaceId = null;
    await _commitLocalSelectionHostedFallback(
      workspace,
      prepared!,
      fallbackWorkspace.id,
      markUnavailable: true,
      lastFailure: null,
      previousViewModel: previousViewModel,
    );
  }
  void _finishStartupUnavailableLocalFallbackSwitch(
    WorkspaceProfile workspace,
  ) {
    if (_pendingStartupLocalFallbackWorkspaceId == workspace.id &&
        !viewModel.usesLocalPersistence) {
      _pendingStartupLocalFallbackWorkspaceId = null;
    }
    _isSwitchingStartupHostedFallback = false;
  }
  Future<WorkspaceProfilesState> _saveLocalWorkspaceAvailability(
    String workspaceId, {
    required bool isAvailable,
  }) async {
    final nextState = await widget.workspaceProfileService
        .saveLocalWorkspaceAvailability(workspaceId, isAvailable: isAvailable);
    if (!mounted) {
      return nextState;
    }
    setState(() {
      _workspaceState = nextState;
    });
    return nextState;
  }
  void _scheduleDeferredStartupLocalWorkspaceRestore(
    WorkspaceProfile workspace,
  ) {
    if (!_shouldScheduleDeferredStartupLocalWorkspaceRestore(workspace)) {
      return;
    }
    final restoreVersion = ++_deferredStartupLocalWorkspaceRestoreVersion;
    unawaited(
      _runDeferredStartupLocalWorkspaceRestore(
        workspace,
        restoreVersion: restoreVersion,
      ),
    );
  }
  bool _shouldScheduleDeferredStartupLocalWorkspaceRestore(
    WorkspaceProfile workspace,
  ) {
    return kIsWeb && widget.repository == null && workspace.isLocal;
  }
  bool _shouldContinueDeferredStartupLocalWorkspaceRestore(
    WorkspaceProfile workspace, {
    required int restoreVersion,
  }) {
    return mounted &&
        restoreVersion == _deferredStartupLocalWorkspaceRestoreVersion &&
        _workspaceState.activeWorkspaceId == workspace.id;
  }
  static const List<Duration> _deferredStartupRestoreRetryDelays = [
    Duration(milliseconds: 100),
    Duration(milliseconds: 150),
    Duration(milliseconds: 250),
    Duration(milliseconds: 400),
    Duration(milliseconds: 600),
  ];
  Future<void> _runDeferredStartupLocalWorkspaceRestore(
    WorkspaceProfile workspace, {
    required int restoreVersion,
  }) async {
    final finalized = await _deferredStartupLocalWorkspaceRestoreLoop(
      workspace,
      restoreVersion: restoreVersion,
    );
    if (finalized) {
      return;
    }
    await _abandonDeferredStartupLocalWorkspaceRestore(
      workspace,
      restoreVersion: restoreVersion,
    );
  }
  Future<bool> _deferredStartupLocalWorkspaceRestoreLoop(
    WorkspaceProfile workspace, {
    required int restoreVersion,
  }) async {
    if (!_shouldContinueDeferredStartupLocalWorkspaceRestore(
      workspace,
      restoreVersion: restoreVersion,
    )) {
      return false;
    }
    return _deferredStartupLocalWorkspaceRestoreAttempt(
      workspace,
      restoreVersion: restoreVersion,
      elapsedWait: Duration.zero,
      attempt: 0,
    );
  }
  Future<bool> _deferredStartupLocalWorkspaceRestoreAttempt(
    WorkspaceProfile workspace, {
    required int restoreVersion,
    required Duration elapsedWait,
    required int attempt,
  }) async {
    if (await _tryDeferredStartupLocalWorkspaceRestore(
      workspace,
      restoreVersion: restoreVersion,
    )) {
      return true;
    }
    return _retryDeferredStartupLocalWorkspaceRestore(
      workspace,
      restoreVersion: restoreVersion,
      elapsedWait: elapsedWait,
      attempt: attempt,
    );
  }
  Future<bool> _retryDeferredStartupLocalWorkspaceRestore(
    WorkspaceProfile workspace, {
    required int restoreVersion,
    required Duration elapsedWait,
    required int attempt,
  }) async {
    const maxStartupRevalidationWait = Duration(seconds: 10);
    final appliedDelay = _deferredRestoreRetryDelay(
      attempt,
      remaining: maxStartupRevalidationWait - elapsedWait,
    );
    if (appliedDelay == null) {
      return false;
    }
    await Future<void>.delayed(appliedDelay);
    if (!_shouldContinueDeferredStartupLocalWorkspaceRestore(
      workspace,
      restoreVersion: restoreVersion,
    )) {
      return false;
    }
    return _deferredStartupLocalWorkspaceRestoreAttempt(
      workspace,
      restoreVersion: restoreVersion,
      elapsedWait: elapsedWait + appliedDelay,
      attempt: attempt + 1,
    );
  }
  Duration? _deferredRestoreRetryDelay(
    int attempt, {
    required Duration remaining,
  }) {
    if (remaining <= Duration.zero) {
      return null;
    }
    final delay = _deferredStartupRestoreRetryDelays[
        math.min(attempt, _deferredStartupRestoreRetryDelays.length - 1)];
    return remaining < delay ? remaining : delay;
  }
  Future<bool> _tryDeferredStartupLocalWorkspaceRestore(
    WorkspaceProfile workspace, {
    required int restoreVersion,
  }) async {
    final prepared = await _prepareBrowserLocalWorkspaceSwitch(
      workspace,
      previousViewModel: viewModel,
      deferAccessRestore: true,
    );
    if (!_shouldContinueDeferredStartupLocalWorkspaceRestore(
      workspace,
      restoreVersion: restoreVersion,
    )) {
      _disposePreparedWorkspaceSwitch(prepared);
      return true;
    }
    return _completeDeferredStartupLocalWorkspaceRestore(
      workspace,
      prepared,
      restoreVersion: restoreVersion,
    );
  }
  void _disposePreparedWorkspaceSwitch(_PreparedWorkspaceSwitch? prepared) {
    if (prepared != null) {
      prepared.viewModel.dispose();
    }
  }
  Future<bool> _completeDeferredStartupLocalWorkspaceRestore(
    WorkspaceProfile workspace,
    _PreparedWorkspaceSwitch? prepared, {
    required int restoreVersion,
  }) async {
    if (prepared != null) {
      await _commitDeferredStartupLocalWorkspaceRestore(
        workspace,
        prepared,
        previousViewModel: viewModel,
      );
      return true;
    }
    if (_shouldStopDeferredStartupLocalWorkspaceRestore(
      _workspaceValidationFailureReason(workspace),
    )) {
      await _markLocalWorkspaceUnavailableAndRefresh(
        workspace,
        restoreVersion: restoreVersion,
      );
      return true;
    }
    return false;
  }
  bool _shouldStopDeferredStartupLocalWorkspaceRestore(String reason) {
    return !_shouldRetryActiveLocalWorkspaceRevalidation(reason) ||
        _requiresBrowserLocalWorkspaceReselection(reason) ||
        _isUnsupportedActiveLocalStartupAccess(reason);
  }
  Future<void> _commitDeferredStartupLocalWorkspaceRestore(
    WorkspaceProfile workspace,
    _PreparedWorkspaceSwitch prepared, {
    required TrackerViewModel previousViewModel,
  }) async {
    await widget.workspaceProfileService.selectProfile(workspace.id);
    final selectedState = await _saveLocalWorkspaceAvailability(
      workspace.id,
      isAvailable: true,
    );
    await _commitPreparedWorkspaceSwitch(
      prepared,
      previousViewModel: previousViewModel,
      workspaceState: selectedState,
    );
  }
  Future<void> _markLocalWorkspaceUnavailableAndRefresh(
    WorkspaceProfile workspace, {
    required int restoreVersion,
  }) async {
    await _saveLocalWorkspaceAvailability(workspace.id, isAvailable: false);
    if (_shouldContinueDeferredStartupLocalWorkspaceRestore(
      workspace,
      restoreVersion: restoreVersion,
    )) {
      await _refreshWorkspaceSwitcherState();
    }
  }
  Future<void> _abandonDeferredStartupLocalWorkspaceRestore(
    WorkspaceProfile workspace, {
    required int restoreVersion,
  }) async {
    if (!_shouldContinueDeferredStartupLocalWorkspaceRestore(
      workspace,
      restoreVersion: restoreVersion,
    )) {
      return;
    }
    await _markLocalWorkspaceUnavailableAndRefresh(
      workspace,
      restoreVersion: restoreVersion,
    );
  }
  bool _isUnsupportedActiveLocalStartupAccess(String reason) {
    final normalizedReason = reason.toLowerCase();
    return normalizedReason.contains(
          'local git startup access is unavailable',
        ) ||
        normalizedReason.contains('unsupported operation: process.run') ||
        normalizedReason.contains('process.run') ||
        normalizedReason.contains('unsupported operation') ||
        normalizedReason.contains('process.start') ||
        normalizedReason.contains('not supported on the web') ||
        normalizedReason.contains('local git runtime is not available') ||
        (normalizedReason.contains('local') &&
            normalizedReason.contains('not available in this build'));
  }
  void _rememberWorkspaceValidationFailure(
    WorkspaceProfile workspace,
    String reason,
  ) {
    if (!mounted) {
      return;
    }
    setState(() {
      if (workspace.isLocal) {
        _localWorkspaceAvailability = <String, bool>{
          ..._localWorkspaceAvailability,
          workspace.id: false,
        };
      } else {
        _authenticatedWorkspaceIds = <String>{..._authenticatedWorkspaceIds}
          ..remove(workspace.id);
        _hostedWorkspaceAccessModes = <String, HostedWorkspaceAccessMode>{
          ..._hostedWorkspaceAccessModes,
          workspace.id: HostedWorkspaceAccessMode.disconnected,
        };
      }
    });
    _workspaceValidationFailures[workspace.id] = reason;
  }
  String _workspaceValidationFailureReason(WorkspaceProfile workspace) {
    return _workspaceValidationFailures[workspace.id] ??
        (workspace.isLocal
            ? 'The local repository path is unavailable.'
            : 'The saved hosted repository could not be opened.');
  }
  String _normalizeWorkspaceFailureReason(Object? source) {
    final raw = switch (source) {
      TrackerMessage(
        kind: TrackerMessageKind.dataLoadFailed,
        error: final error?,
      ) =>
        error,
      TrackerMessage(
        kind: TrackerMessageKind.githubConnectionFailed,
        error: final error?,
      ) =>
        error,
      TrackerMessage(
        kind: TrackerMessageKind.storedGitHubTokenInvalid,
        error: final error?,
      ) =>
        error,
      TrackerMessage(
        kind: TrackerMessageKind.repositoryConfigFallback,
        error: final error?,
      ) =>
        error,
      _ => '$source',
    }.trim();
    if (raw.isEmpty || raw == 'null') {
      return 'The workspace could not be opened.';
    }
    return raw
        .replaceFirst(RegExp(r'^(Exception|Bad state):\s*'), '')
        .replaceFirst(RegExp(r'^Invalid argument\(s\):\s*'), '');
  }
  Future<void> _initializeWorkspaceProfiles() async {
    final loadedState = await widget.workspaceProfileService.loadState();
    final startsWithoutSavedWorkspaces =
        shouldOpenProjectSettingsForStartupWithoutSavedWorkspaces(
          isWeb: kIsWeb,
          hasRepository: widget.repository != null,
          hasProfiles: loadedState.hasProfiles,
        );
    if (!mounted) {
      return;
    }
    _pendingStartupLocalFallbackWorkspaceId =
        _initialStartupLocalFallbackWorkspaceId(loadedState);
    setState(() {
      _workspaceState = loadedState;
    });
    await _awaitActiveLocalWorkspaceRevalidation(loadedState);
    if (!mounted) {
      return;
    }
    var startupState = await widget.workspaceProfileService.loadState();
    if (!mounted) {
      return;
    }
    setState(() {
      _workspaceState = startupState;
    });
    await _refreshWorkspaceSwitcherState(startupState);
    if (widget.repository != null) {
      await _initializeRepositoryWorkspaceStartup(startupState);
      return;
    }
    if (_shouldReuseActiveWorkspaceStartup()) {
      _scheduleWebStartupRefresh();
      return;
    }
    await _initializeProfileWorkspaceStartup(startsWithoutSavedWorkspaces);
  }
  String? _initialStartupLocalFallbackWorkspaceId(
    WorkspaceProfilesState loadedState,
  ) {
    final selectedWorkspace = loadedState.selectedWorkspace;
    return widget.repository == null &&
            kIsWeb &&
            selectedWorkspace?.isLocal == true
        ? selectedWorkspace!.id
        : null;
  }
  bool _shouldReuseActiveWorkspaceStartup() {
    return _workspaceProfilesReady &&
        _workspaceState.activeWorkspaceId != null &&
        viewModel.workspaceId == _workspaceState.activeWorkspaceId;
  }
  Future<void> _initializeRepositoryWorkspaceStartup(
    WorkspaceProfilesState startupState,
  ) async {
    if (startupState.selectedWorkspace case final activeWorkspace?) {
      viewModel.updateWorkspaceScope(activeWorkspace.id);
    }
    setState(() {
      _workspaceProfilesReady = true;
    });
    _pendingStartupLocalFallbackWorkspaceId = null;
    await _awaitStartupLoadWithHostedFallback(
      viewModel,
      loadFuture: viewModel.load(deferAccessRestore: true),
      allowHostedFallback: kIsWeb,
    );
  }
  Future<void> _initializeProfileWorkspaceStartup(
    bool startsWithoutSavedWorkspaces,
  ) async {
    var startupState = await widget.workspaceProfileService.loadState();
    if (!mounted) {
      return;
    }
    if (startupState.hasProfiles) {
      await _restoreStartupWorkspaceProfiles(startupState);
      return;
    }
    if (_shouldShowWorkspaceOnboarding(startupState)) {
      _enterWorkspaceOnboardingStartup();
      return;
    }
    await _initializeWorkspaceWithoutProfiles(startsWithoutSavedWorkspaces);
  }
  Future<void> _restoreStartupWorkspaceProfiles(
    WorkspaceProfilesState startupState,
  ) async {
    if (kIsWeb) {
      await _restoreWebStartupWorkspaceProfiles(startupState);
      return;
    }
    final restored = await _restoreWorkspaceFromSavedState(
      startupState,
      allowFallbackFromActive: false,
    );
    if (!restored) {
      await _handleStartupWorkspaceRestoreFailure(startupState);
    }
  }
  Future<void> _restoreWebStartupWorkspaceProfiles(
    WorkspaceProfilesState startupState,
  ) async {
    final restored = await _restoreWorkspaceFromSavedState(
      startupState,
      allowFallbackFromActive: false,
      deferAccessRestore: true,
      preserveActiveLocalSelectionOnUnsupportedAccess: true,
    );
    _scheduleWebStartupRefresh();
    if (restored || !mounted) {
      return;
    }
    await _handleStartupWorkspaceRestoreFailure(startupState);
  }
  void _enterWorkspaceOnboardingStartup() {
    setState(() {
      _showsWorkspaceOnboarding = true;
      _workspaceProfilesReady = true;
    });
    _pendingStartupLocalFallbackWorkspaceId = null;
  }
  Future<void> _initializeWorkspaceWithoutProfiles(
    bool startsWithoutSavedWorkspaces,
  ) async {
    await _awaitStartupLoadWithHostedFallback(
      viewModel,
      loadFuture: viewModel.load(deferAccessRestore: true),
      allowHostedFallback: kIsWeb,
    );
    await _ensureCurrentContextWorkspaceMigration();
    await _applyMigratedWorkspaceStartupState(startsWithoutSavedWorkspaces);
  }
  void _openProjectSettingsIfStartingFresh(bool startsWithoutSavedWorkspaces) {
    if (startsWithoutSavedWorkspaces) {
      viewModel.openProjectSettings();
    }
  }

  Future<void> _applyMigratedWorkspaceStartupState(
    bool startsWithoutSavedWorkspaces,
  ) async {
    if (!mounted) {
      return;
    }
    final migratedState = await widget.workspaceProfileService.loadState();
    if (!mounted) {
      return;
    }
    setState(() {
      _workspaceState = migratedState;
      _showsWorkspaceOnboarding = _shouldShowWorkspaceOnboarding(migratedState);
      _workspaceProfilesReady = true;
    });
    _pendingStartupLocalFallbackWorkspaceId = null;
    _openProjectSettingsIfStartingFresh(startsWithoutSavedWorkspaces);
  }
  Future<void> _handleStartupWorkspaceRestoreFailure(
    WorkspaceProfilesState state,
  ) async {
    var nextState = state;
    if (state.activeWorkspaceId != null) {
      nextState = await widget.workspaceProfileService
          .clearActiveWorkspaceSelection();
      viewModel.updateWorkspaceScope(null);
      await _refreshWorkspaceSwitcherState(nextState);
    }
    if (!mounted) {
      return;
    }
    setState(() {
      _workspaceState = nextState;
      _showsWorkspaceOnboarding = true;
      _workspaceProfilesReady = true;
    });
  }
  void _scheduleWebStartupRefresh() {
    if (!kIsWeb) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback(_refreshAfterWebStartupFrame);
  }
  void _refreshAfterWebStartupFrame(Duration timestamp) {
    if (!mounted) {
      return;
    }
    setState(() {});
    WidgetsBinding.instance.addPostFrameCallback(
      _refreshAfterNextWebStartupFrame,
    );
  }
  void _refreshAfterNextWebStartupFrame(Duration timestamp) {
    if (!mounted) {
      return;
    }
    setState(() {});
  }
  Future<void> _awaitActiveLocalWorkspaceRevalidation(
    WorkspaceProfilesState state,
  ) async {
    if (widget.repository != null || kIsWeb) {
      return;
    }
    final activeWorkspace = state.selectedWorkspace;
    if (activeWorkspace == null || !activeWorkspace.isLocal) {
      return;
    }
    const retryDelays = <Duration>[
      Duration(milliseconds: 100),
      Duration(milliseconds: 150),
      Duration(milliseconds: 250),
      Duration(milliseconds: 400),
      Duration(milliseconds: 600),
    ];
    const maxStartupRevalidationWait = Duration(seconds: 10);
    var elapsedWait = Duration.zero;
    var attempt = 0;
    while (true) {
      final validationReady = await _tryAwaitActiveLocalWorkspaceOpen(
        activeWorkspace,
      );
      if (validationReady) {
        return;
      }
      if (!mounted) {
        return;
      }
      final remaining = maxStartupRevalidationWait - elapsedWait;
      if (remaining <= Duration.zero) {
        return;
      }
      final delay = retryDelays[math.min(attempt, retryDelays.length - 1)];
      final appliedDelay = remaining < delay ? remaining : delay;
      await Future<void>.delayed(appliedDelay);
      if (!mounted) {
        return;
      }
      elapsedWait += appliedDelay;
      attempt += 1;
    }
  }
  Future<bool> _tryAwaitActiveLocalWorkspaceOpen(
    WorkspaceProfile workspace,
  ) async {
    try {
      final repository = await _openWorkspaceRepository(workspace);
      await repository.loadSnapshot();
      return true;
    } on UnsupportedError {
      return true;
    } on Object catch (error) {
      if (_isUnavailableBrowserLocalWorkspaceAccess(error)) {
        await _saveLocalWorkspaceAvailability(workspace.id, isAvailable: false);
        return true;
      }
      return !_shouldRetryActiveLocalWorkspaceRevalidation(error);
    }
  }
  bool _isUnavailableBrowserLocalWorkspaceAccess(Object error) {
    return _requiresBrowserLocalWorkspaceReselection(
      _normalizeWorkspaceFailureReason(error),
    );
  }
  bool _requiresBrowserLocalWorkspaceReselection(String reason) {
    final normalizedReason = reason.toLowerCase();
    return normalizedReason.contains(
          'saved local workspace access is unavailable until the folder is reselected in this browser',
        ) ||
        normalizedReason.contains('reselected in this browser');
  }
  bool _shouldRetryActiveLocalWorkspaceRevalidation(Object error) {
    final reason = _normalizeWorkspaceFailureReason(error).toLowerCase();
    return reason.contains('file system access') ||
        reason.contains('handle revalidation') ||
        reason.contains('revalidation') ||
        reason.contains('busy') ||
        reason.contains('temporar') ||
        reason.contains('transient') ||
        reason.contains('locked') ||
        reason.contains('unavailable') ||
        reason.contains('permission') ||
        reason.contains('pending');
  }
  bool _shouldShowWorkspaceOnboarding(WorkspaceProfilesState state) {
    return shouldShowWorkspaceOnboardingForStartup(
      isWeb: kIsWeb,
      hasRepository: widget.repository != null,
      hasProfiles: state.hasProfiles,
    );
  }
  Future<void> _switchToLocalRepository({
    required String repositoryPath,
    required String defaultBranch,
    required String writeBranch,
  }) async {
    await _switchToLocalRepositoryWithProfile(
      repositoryPath: repositoryPath,
      defaultBranch: defaultBranch,
      writeBranch: writeBranch,
    );
  }
  bool _hasEmptyWorkspaceConfiguration(
    String target,
    String defaultBranch,
    String writeBranch,
  ) {
    return target.isEmpty || defaultBranch.isEmpty || writeBranch.isEmpty;
  }

  Future<WorkspaceProfile?> _createOrFindSavedWorkspaceProfile(
    WorkspaceProfileInput input,
    bool Function(WorkspaceProfile) matches,
  ) async {
    try {
      return await widget.workspaceProfileService.createProfile(
        input,
        select: false,
      );
    } on WorkspaceProfileException {
      final savedState = await widget.workspaceProfileService.loadState();
      return savedState.profiles.firstWhere(matches);
    }
  }

  bool _matchesWorkspaceProfileTarget(
    WorkspaceProfile profile, {
    required WorkspaceProfileTargetType targetType,
    required String target,
  }) =>
      profile.targetType == targetType && profile.normalizedTarget == target;

  bool _matchesWorkspaceProfile(
    WorkspaceProfile profile, {
    required WorkspaceProfileTargetType targetType,
    required String target,
    required String defaultBranch,
    required String writeBranch,
  }) {
    return _matchesWorkspaceProfileTarget(
          profile,
          targetType: targetType,
          target: target,
        ) &&
        profile.normalizedDefaultBranch == defaultBranch &&
        profile.normalizedWriteBranch == writeBranch;
  }

  Future<void> _switchToLocalRepositoryWithProfile({
    required String repositoryPath,
    required String defaultBranch,
    required String writeBranch,
    String? displayName,
  }) async {
    final normalizedRepositoryPath = normalizeWorkspaceTarget(
      WorkspaceProfileTargetType.local,
      repositoryPath,
    );
    final normalizedDefaultBranch = normalizeWorkspaceBranch(defaultBranch);
    final normalizedWriteBranch = normalizeWorkspaceBranch(writeBranch);
    if (_hasEmptyWorkspaceConfiguration(
      normalizedRepositoryPath,
      normalizedDefaultBranch,
      normalizedWriteBranch,
    )) {
      return;
    }
    final configurationKey =
        '$normalizedRepositoryPath\n$normalizedDefaultBranch\n$normalizedWriteBranch';
    if (_activeLocalGitConfigurationKey == configurationKey ||
        _pendingLocalGitConfigurationKey == configurationKey) {
      return;
    }
    _pendingLocalGitConfigurationKey = configurationKey;
    final previousViewModel = viewModel;
    _rememberHostedRepositoryConfiguration(previousViewModel);
    try {
      WorkspaceProfile? workspace;
      if (widget.repository == null) {
        workspace = await _createOrFindSavedWorkspaceProfile(
          WorkspaceProfileInput(
            targetType: WorkspaceProfileTargetType.local,
            target: normalizedRepositoryPath,
            defaultBranch: normalizedDefaultBranch,
            writeBranch: normalizedWriteBranch,
            displayName: displayName,
          ),
          (profile) => _matchesWorkspaceProfile(
            profile,
            targetType: WorkspaceProfileTargetType.local,
            target: normalizedRepositoryPath,
            defaultBranch: normalizedDefaultBranch,
            writeBranch: normalizedWriteBranch,
          ),
        );
      }
      final prepared = await _prepareWorkspaceSwitch(
        workspace ??
            WorkspaceProfile.create(
              WorkspaceProfileInput(
                targetType: WorkspaceProfileTargetType.local,
                target: normalizedRepositoryPath,
                defaultBranch: normalizedDefaultBranch,
                writeBranch: normalizedWriteBranch,
              ),
            ),
        previousViewModel: previousViewModel,
        showFailureMessage: true,
      );
      if (prepared == null) {
        return;
      }
      WorkspaceProfilesState? selectedState;
      if (workspace != null) {
        selectedState = await widget.workspaceProfileService.selectProfile(
          workspace.id,
        );
        selectedState = await _saveLocalWorkspaceAvailability(
          workspace.id,
          isAvailable: true,
        );
      }
      await _commitPreparedWorkspaceSwitch(
        prepared,
        previousViewModel: previousViewModel,
        workspaceState: selectedState,
      );
    } finally {
      if (_pendingLocalGitConfigurationKey == configurationKey) {
        _pendingLocalGitConfigurationKey = null;
      }
    }
  }
  Future<void> _switchToHostedRepository({
    required String repository,
    required String defaultBranch,
    required String writeBranch,
  }) async {
    final normalizedRepository = normalizeWorkspaceTarget(
      WorkspaceProfileTargetType.hosted,
      repository,
    );
    final normalizedDefaultBranch = normalizeWorkspaceBranch(defaultBranch);
    final normalizedWriteBranch = normalizeWorkspaceBranch(writeBranch);
    if (_hasEmptyWorkspaceConfiguration(
      normalizedRepository,
      normalizedDefaultBranch,
      normalizedWriteBranch,
    )) {
      return;
    }
    final previousViewModel = viewModel;
    WorkspaceProfile? workspace;
    if (widget.repository == null) {
      workspace = await _createOrFindSavedWorkspaceProfile(
        WorkspaceProfileInput(
          targetType: WorkspaceProfileTargetType.hosted,
          target: normalizedRepository,
          defaultBranch: normalizedDefaultBranch,
          writeBranch: normalizedWriteBranch,
        ),
        (profile) => _matchesWorkspaceProfile(
          profile,
          targetType: WorkspaceProfileTargetType.hosted,
          target: normalizedRepository,
          defaultBranch: normalizedDefaultBranch,
          writeBranch: normalizedWriteBranch,
        ),
      );
    }
    final targetWorkspace =
        workspace ??
        WorkspaceProfile.create(
          WorkspaceProfileInput(
            targetType: WorkspaceProfileTargetType.hosted,
            target: normalizedRepository,
            defaultBranch: normalizedDefaultBranch,
            writeBranch: normalizedWriteBranch,
          ),
        );
    final prepared = await _prepareWorkspaceSwitch(
      targetWorkspace,
      previousViewModel: previousViewModel,
      showFailureMessage: true,
      deferAccessRestore: _shouldDeferAccessRestoreForWorkspace(
        targetWorkspace,
      ),
    );
    if (prepared == null) {
      return;
    }
    WorkspaceProfilesState? selectedState;
    if (workspace != null) {
      selectedState = await widget.workspaceProfileService.selectProfile(
        workspace.id,
      );
      selectedState =
          await _persistPreparedHostedWorkspaceState(
            prepared,
            workspaceState: selectedState,
          ) ??
          selectedState;
    }
    await _commitPreparedWorkspaceSwitch(
      prepared,
      previousViewModel: previousViewModel,
      workspaceState: selectedState,
    );
  }
  Future<void> _reloadCurrentHostedRepository() async {
    final previousViewModel = viewModel;
    final nextViewModel = _createViewModel(
      repository: widget.repository,
      previous: previousViewModel,
      autoLoad: false,
      workspaceId: null,
    );
    await nextViewModel.load();
    if (!mounted) {
      nextViewModel.dispose();
      return;
    }
    setState(() {
      viewModel = nextViewModel;
      _rememberHostedRepositoryConfiguration(nextViewModel);
      _activeLocalGitConfigurationKey = null;
      _isCreateIssueVisible = false;
      _createIssuePrefill = null;
      _pendingWorkspaceRestoreFailure = null;
    });
    if (!identical(previousViewModel, nextViewModel)) {
      previousViewModel.dispose();
    }
  }

  Future<void> _switchToLastHostedRepository() async {
    final configuration = _lastHostedRepositoryConfiguration;
    if (configuration == null) {
      return;
    }
    if (widget.repository != null) {
      await _reloadCurrentHostedRepository();
      return;
    }
    await _switchToHostedRepository(
      repository: configuration.repository,
      defaultBranch: configuration.defaultBranch,
      writeBranch: configuration.writeBranch,
    );
  }
  void _rememberHostedRepositoryConfiguration(TrackerViewModel model) {
    if (model.usesLocalPersistence) {
      return;
    }
    final project = model.project;
    if (project == null || project.repository.trim().isEmpty) {
      return;
    }
    _lastHostedRepositoryConfiguration = _HostedRepositoryConfiguration(
      repository: project.repository,
      defaultBranch: project.branch,
      writeBranch: project.branch,
    );
  }
  Future<void> _switchToWorkspace(
    WorkspaceProfile workspace, {
    String? workspaceSwitcherFocusWorkspaceId,
  }) async {
    final preservedBrowserScrollSnapshot =
        _isDesktopWorkspaceSwitcherVisible && kIsWeb
        ? (_desktopWorkspaceSwitcherScrollSnapshot ??
              browser_workspace_switcher_focus_monitor
                  .captureBrowserViewportScrollSnapshot())
        : null;
    final previousViewModel = viewModel;
    final prepared = await _prepareWorkspaceSwitch(
      workspace,
      previousViewModel: previousViewModel,
      showFailureMessage: true,
      deferAccessRestore: _shouldDeferAccessRestoreForWorkspace(workspace),
    );
    if (prepared == null) {
      return;
    }
    var selectedState = await widget.workspaceProfileService.selectProfile(
      workspace.id,
    );
    if (workspace.isLocal) {
      selectedState = await _saveLocalWorkspaceAvailability(
        workspace.id,
        isAvailable: true,
      );
    }
    selectedState =
        await _persistPreparedHostedWorkspaceState(
          prepared,
          workspaceState: selectedState,
        ) ??
        selectedState;
    await _commitPreparedWorkspaceSwitch(
      prepared,
      previousViewModel: previousViewModel,
      workspaceState: selectedState,
      workspaceSwitcherFocusWorkspaceId: workspaceSwitcherFocusWorkspaceId,
      preservedBrowserScrollSnapshot: preservedBrowserScrollSnapshot,
    );
  }
  bool _shouldPreserveStartupHostedFallback(_PreparedWorkspaceSwitch prepared) {
    return _startupHostedFallbackWorkspaceId != null &&
        prepared.workspace?.isHosted == true &&
        prepared.workspace?.id == _startupHostedFallbackWorkspaceId;
  }

  bool _shouldClearStartupHostedFallbackAfterCommit(
    bool preservesStartupHostedFallback,
  ) {
    return preservesStartupHostedFallback &&
        !_isPersistingStartupHostedFallbackSelection &&
        viewModel.workspaceId == _startupHostedFallbackWorkspaceId;
  }

  void _applyPreparedWorkspaceSwitchState(
    _PreparedWorkspaceSwitch prepared, {
    WorkspaceProfilesState? workspaceState,
    String? workspaceSwitcherFocusWorkspaceId,
  }) {
    viewModel = prepared.viewModel;
    _rememberHostedRepositoryConfiguration(prepared.viewModel);
    _activeLocalGitConfigurationKey = prepared.localConfigurationKey;
    _isCreateIssueVisible = false;
    _createIssuePrefill = null;
    _showsWorkspaceOnboarding = false;
    _workspaceProfilesReady = true;
    _pendingWorkspaceRestoreFailure = null;
    if (workspaceState != null) {
      _workspaceState = workspaceState;
    } else if (prepared.workspace != null) {
      _workspaceState = _workspaceState.copyWith(
        activeWorkspaceId: prepared.workspace!.id,
      );
    }
    if (workspaceSwitcherFocusWorkspaceId != null) {
      _requestedWorkspaceSwitcherRowFocusId = workspaceSwitcherFocusWorkspaceId;
      _workspaceSwitcherRowFocusRequestVersion += 1;
    } else {
      _requestedWorkspaceSwitcherRowFocusId = null;
    }
  }

  void _restoreBrowserViewportScrollSnapshot(
    browser_workspace_switcher_focus_monitor.BrowserViewportScrollSnapshot?
    snapshot,
  ) {
    if (snapshot == null) {
      return;
    }
    browser_workspace_switcher_focus_monitor
        .restoreBrowserViewportScrollSnapshot(snapshot: snapshot);
  }

  void _restoreWorkspaceSwitcherRowFocusAfterCommit(
    String workspaceSwitcherFocusWorkspaceId,
    browser_workspace_switcher_focus_monitor.BrowserViewportScrollSnapshot?
    preservedBrowserScrollSnapshot,
  ) {
    if (!mounted || !_isDesktopWorkspaceSwitcherVisible) {
      return;
    }
    browser_workspace_switcher_focus_monitor
        .syncBrowserWorkspaceSwitcherRowTabIndices(
          activeWorkspaceId: workspaceSwitcherFocusWorkspaceId,
        );
    _requestDesktopWorkspaceSwitcherBrowserFocus(
      browserWorkspaceSwitcherRowSemanticsIdentifier(
        workspaceSwitcherFocusWorkspaceId,
      ),
    );
    _restoreBrowserViewportScrollSnapshot(preservedBrowserScrollSnapshot);
  }

  void _restoreWorkspaceSwitcherScopeFocusAfterCommit(
    browser_workspace_switcher_focus_monitor.BrowserViewportScrollSnapshot?
    preservedBrowserScrollSnapshot,
  ) {
    if (!mounted || !_isDesktopWorkspaceSwitcherVisible) {
      return;
    }
    _desktopWorkspaceSwitcherFocusScopeNode.requestFocus();
    _restoreBrowserViewportScrollSnapshot(preservedBrowserScrollSnapshot);
  }

  void _scheduleDesktopWorkspaceSwitcherFocusAfterCommit({
    String? workspaceSwitcherFocusWorkspaceId,
    browser_workspace_switcher_focus_monitor.BrowserViewportScrollSnapshot?
    preservedBrowserScrollSnapshot,
  }) {
    if (!_isDesktopWorkspaceSwitcherVisible) {
      return;
    }
    if (workspaceSwitcherFocusWorkspaceId != null) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _restoreWorkspaceSwitcherRowFocusAfterCommit(
          workspaceSwitcherFocusWorkspaceId,
          preservedBrowserScrollSnapshot,
        ),
      );
    } else {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _restoreWorkspaceSwitcherScopeFocusAfterCommit(
          preservedBrowserScrollSnapshot,
        ),
      );
    }
  }

  Future<void> _commitPreparedWorkspaceSwitch(
    _PreparedWorkspaceSwitch prepared, {
    required TrackerViewModel previousViewModel,
    WorkspaceProfilesState? workspaceState,
    String? workspaceSwitcherFocusWorkspaceId,
    browser_workspace_switcher_focus_monitor.BrowserViewportScrollSnapshot?
    preservedBrowserScrollSnapshot,
  }) async {
    if (!mounted) {
      prepared.viewModel.dispose();
      return;
    }
    final preservesStartupHostedFallback =
        _shouldPreserveStartupHostedFallback(prepared);
    if (!preservesStartupHostedFallback) {
      _startupHostedFallbackWorkspaceId = null;
      _isPersistingStartupHostedFallbackSelection = false;
    }
    setState(() {
      _applyPreparedWorkspaceSwitchState(
        prepared,
        workspaceState: workspaceState,
        workspaceSwitcherFocusWorkspaceId: workspaceSwitcherFocusWorkspaceId,
      );
    });
    if (prepared.workspace == null || !prepared.workspace!.isLocal) {
      _pendingStartupLocalFallbackWorkspaceId = null;
    }
    if (!identical(previousViewModel, prepared.viewModel)) {
      previousViewModel.dispose();
    }
    await _refreshWorkspaceSwitcherState(workspaceState ?? _workspaceState);
    if (_shouldClearStartupHostedFallbackAfterCommit(
      preservesStartupHostedFallback,
    )) {
      _startupHostedFallbackWorkspaceId = null;
    }
    _scheduleDesktopWorkspaceSwitcherFocusAfterCommit(
      workspaceSwitcherFocusWorkspaceId: workspaceSwitcherFocusWorkspaceId,
      preservedBrowserScrollSnapshot: preservedBrowserScrollSnapshot,
    );
  }
  bool _hasValidLegacyContext(WorkspaceProfileInput? currentContext) =>
      currentContext != null && currentContext.isValid;

  bool _needsLegacyContextProfileBootstrap(
    WorkspaceProfile? workspace,
    WorkspaceProfileInput? currentContext,
    WorkspaceProfilesState updatedState,
  ) {
    if (workspace != null) {
      return false;
    }
    if (!_hasValidLegacyContext(currentContext)) {
      return false;
    }
    return !updatedState.hasProfiles;
  }

  Future<WorkspaceProfile?> _createLegacyContextProfile(
    WorkspaceProfileInput currentContext,
  ) async {
    try {
      return await widget.workspaceProfileService.createProfile(currentContext);
    } on WorkspaceProfileException {
      final updatedState = await widget.workspaceProfileService.loadState();
      return updatedState.activeWorkspace;
    }
  }

  Future<({WorkspaceProfile? workspace, WorkspaceProfilesState updatedState})>
  _migrateLegacyCurrentContextProfile(WorkspaceProfileInput? currentContext) async {
    var workspace = await widget.workspaceProfileService
        .ensureLegacyContextMigrated(currentContext);
    var updatedState = await widget.workspaceProfileService.loadState();
    if (_needsLegacyContextProfileBootstrap(
      workspace,
      currentContext,
      updatedState,
    )) {
      workspace = await _createLegacyContextProfile(currentContext!);
      updatedState = await widget.workspaceProfileService.loadState();
    }
    return (workspace: workspace, updatedState: updatedState);
  }

  Future<void> _applyCurrentContextWorkspaceMigration(
    ({WorkspaceProfile? workspace, WorkspaceProfilesState updatedState})
    migration,
  ) async {
    if (!mounted) {
      return;
    }
    setState(() {
      _workspaceState = migration.updatedState;
    });
    if (migration.workspace != null) {
      viewModel.updateWorkspaceScope(migration.workspace!.id);
    }
    await _refreshWorkspaceSwitcherState(migration.updatedState);
  }

  Future<void> _ensureCurrentContextWorkspaceMigration() async {
    if (widget.repository != null) {
      return;
    }
    final currentContext = _workspaceProfileInputForCurrentContext();
    final migration = await _migrateLegacyCurrentContextProfile(currentContext);
    await _applyCurrentContextWorkspaceMigration(migration);
  }
  WorkspaceProfileInput? _workspaceProfileInputForCurrentContext() {
    final project = viewModel.project;
    if (project == null) {
      return null;
    }
    return WorkspaceProfileInput(
      targetType: viewModel.usesLocalPersistence
          ? WorkspaceProfileTargetType.local
          : WorkspaceProfileTargetType.hosted,
      target: project.repository,
      defaultBranch: project.branch,
      writeBranch: project.branch,
    );
  }
  Future<void> _selectWorkspaceProfile(WorkspaceProfile workspace) async {
    if (widget.repository != null) {
      return;
    }
    await _switchToWorkspace(workspace);
  }
  void _showWorkspaceRestoreRetryFailure() {
    if (!mounted) {
      return;
    }
    if (_pendingWorkspaceRestoreFailure case final failure?) {
      viewModel.showMessage(
        TrackerMessage.workspaceRestoreFailed(
          workspaceName: failure.workspaceName,
          reason: failure.reason,
        ),
      );
    }
    setState(() {
      _showsWorkspaceOnboarding = true;
    });
  }

  Future<void> _applyRetriedWorkspaceRestoreState(
    WorkspaceProfilesState nextState,
  ) async {
    if (!mounted) {
      return;
    }
    setState(() {
      _workspaceState = nextState;
      _workspaceProfilesReady = true;
    });
    await _refreshWorkspaceSwitcherState(nextState);
    final restored = await _restoreWorkspaceFromSavedState(nextState);
    if (restored) {
      return;
    }
    _showWorkspaceRestoreRetryFailure();
  }

  Future<void> _retryWorkspaceRestore() async {
    if (widget.repository != null) {
      return;
    }
    final nextState = await widget.workspaceProfileService.loadState();
    await _applyRetriedWorkspaceRestoreState(nextState);
  }
  Future<void> _retryStartupRecovery() async {
    await viewModel.retryStartupRecovery();
    if (!mounted) {
      return;
    }
    await _ensureCurrentContextWorkspaceMigrationIfNeeded();
  }
  Future<void> _commitBrowserLocalWorkspaceSwitch(
    _PreparedWorkspaceSwitch prepared, {
    required WorkspaceProfile workspace,
    required TrackerViewModel previousViewModel,
  }) async {
    var selectedState = await widget.workspaceProfileService.selectProfile(
      workspace.id,
    );
    selectedState = await _saveLocalWorkspaceAvailability(
      workspace.id,
      isAvailable: true,
    );
    await _commitPreparedWorkspaceSwitch(
      prepared,
      previousViewModel: previousViewModel,
      workspaceState: selectedState,
    );
  }

  Future<String?> _pickUnavailableLocalWorkspaceTarget(
    WorkspaceProfile workspace,
  ) async {
    String? selectedPath;
    try {
      selectedPath = await widget.workspaceDirectoryPicker(
        initialDirectory: workspace.target,
      );
    } on WorkspaceDirectorySelectionMismatchException catch (error) {
      await _showUnavailableLocalWorkspaceRetryMismatch(
        workspace,
        message: error.message,
      );
      return null;
    }
    if (!mounted || selectedPath == null || selectedPath.trim().isEmpty) {
      return null;
    }
    final normalizedTarget = normalizeWorkspaceTarget(
      WorkspaceProfileTargetType.local,
      selectedPath,
    );
    if (normalizedTarget.isEmpty) {
      return null;
    }
    if (normalizedTarget != workspace.normalizedTarget) {
      await _showUnavailableLocalWorkspaceRetryMismatch(
        workspace,
        message:
            'Selected directory does not match the saved workspace configuration.',
      );
      return null;
    }
    return normalizedTarget;
  }

  Future<void> _retryUnavailableLocalWorkspaceWithSelectedTarget(
    WorkspaceProfile nextWorkspace, {
    required TrackerViewModel previousViewModel,
  }) async {
    final prepared =
        await _prepareBrowserLocalWorkspaceSwitchWithLoader(
          nextWorkspace,
          previousViewModel: previousViewModel,
          repositoryLoader: widget.requestBrowserLocalRepositoryAccess,
        ) ??
        await _prepareWorkspaceSwitch(
          nextWorkspace,
          previousViewModel: previousViewModel,
          showFailureMessage: false,
        );
    if (prepared != null) {
      await _commitBrowserLocalWorkspaceSwitch(
        prepared,
        workspace: nextWorkspace,
        previousViewModel: previousViewModel,
      );
      return;
    }
    var reason = _workspaceValidationFailureReason(nextWorkspace);
    if (_isUnsupportedActiveLocalStartupAccess(reason)) {
      final browserPrepared = await _prepareBrowserLocalWorkspaceSwitch(
        nextWorkspace,
        previousViewModel: previousViewModel,
      );
      if (browserPrepared != null) {
        await _commitBrowserLocalWorkspaceSwitch(
          browserPrepared,
          workspace: nextWorkspace,
          previousViewModel: previousViewModel,
        );
        return;
      }
      reason = _workspaceValidationFailureReason(nextWorkspace);
    }
    previousViewModel.showMessage(
      TrackerMessage.workspaceSwitchFailed(
        workspaceName: nextWorkspace.displayName,
        reason: reason,
      ),
    );
  }

  Future<void> _retryUnavailableLocalWorkspace(
    WorkspaceProfile workspace,
  ) async {
    if (widget.repository != null || !workspace.isLocal) {
      return;
    }
    final previousViewModel = viewModel;
    final nextWorkspace = workspace;
    if (!mounted) {
      return;
    }
    final browserPrepared = await _prepareBrowserLocalWorkspaceSwitch(
      nextWorkspace,
      previousViewModel: previousViewModel,
    );
    if (browserPrepared != null) {
      await _commitBrowserLocalWorkspaceSwitch(
        browserPrepared,
        workspace: nextWorkspace,
        previousViewModel: previousViewModel,
      );
      return;
    }
    final browserReauthenticated =
        await _prepareBrowserLocalWorkspaceSwitchWithLoader(
          nextWorkspace,
          previousViewModel: previousViewModel,
          repositoryLoader: widget.requestBrowserLocalRepositoryAccess,
        );
    if (browserReauthenticated != null) {
      await _commitBrowserLocalWorkspaceSwitch(
        browserReauthenticated,
        workspace: nextWorkspace,
        previousViewModel: previousViewModel,
      );
      return;
    }
    final normalizedTarget = await _pickUnavailableLocalWorkspaceTarget(
      workspace,
    );
    if (normalizedTarget == null) {
      return;
    }
    if (!mounted) {
      return;
    }
    await _retryUnavailableLocalWorkspaceWithSelectedTarget(
      nextWorkspace,
      previousViewModel: previousViewModel,
    );
  }
  Future<void> _showUnavailableLocalWorkspaceRetryMismatch(
    WorkspaceProfile workspace, {
    required String message,
  }) async {
    _rememberWorkspaceValidationFailure(workspace, message);
    await _saveLocalWorkspaceAvailability(workspace.id, isAvailable: false);
    if (!mounted) {
      return;
    }
    viewModel.showMessage(
      TrackerMessage.workspaceSwitchFailed(
        workspaceName: workspace.displayName,
        reason: message,
      ),
    );
  }
  Future<bool> _restoreActiveWorkspaceAfterDeletion(
    WorkspaceProfilesState nextState,
  ) async {
    final nextActiveWorkspace = nextState.activeWorkspace;
    if (nextActiveWorkspace == null) {
      return false;
    }
    return _restoreWorkspaceFromSavedState(nextState);
  }

  void _showWorkspaceOnboardingAfterDeletion() {
    viewModel.updateWorkspaceScope(null);
    setState(() {
      _activeLocalGitConfigurationKey = null;
      _isCreateIssueVisible = false;
      _createIssuePrefill = null;
      _workspaceProfilesReady = true;
      _showsWorkspaceOnboarding = true;
    });
  }

  Future<void> _showDefaultWorkspaceAfterDeletion() async {
    viewModel.updateWorkspaceScope(null);
    if (widget.repository != null) {
      return;
    }
    final previousViewModel = viewModel;
    final nextViewModel = _createViewModel(autoLoad: false, workspaceId: null);
    setState(() {
      viewModel = nextViewModel;
      _activeLocalGitConfigurationKey = null;
      _isCreateIssueVisible = false;
      _createIssuePrefill = null;
      _workspaceProfilesReady = true;
    });
    previousViewModel.dispose();
    await nextViewModel.load();
    if (_pendingWorkspaceRestoreFailure case final failure?) {
      nextViewModel.showMessage(
        TrackerMessage.workspaceRestoreFailed(
          workspaceName: failure.workspaceName,
          reason: failure.reason,
        ),
      );
    }
    nextViewModel.openProjectSettings();
  }

  Future<void> _deleteWorkspaceProfile(WorkspaceProfile workspace) async {
    final nextState = await widget.workspaceProfileService.deleteProfile(
      workspace.id,
    );
    if (!mounted) {
      return;
    }
    setState(() {
      _workspaceState = nextState;
      _showsWorkspaceOnboarding = _shouldShowWorkspaceOnboarding(nextState);
    });
    await _refreshWorkspaceSwitcherState(nextState);
    if (await _restoreActiveWorkspaceAfterDeletion(nextState)) {
      return;
    }
    if (_shouldShowWorkspaceOnboarding(nextState)) {
      _showWorkspaceOnboardingAfterDeletion();
      return;
    }
    await _showDefaultWorkspaceAfterDeletion();
  }
  Future<void> _addWorkspaceProfile(WorkspaceProfileInput input) async {
    final normalizedInput = WorkspaceProfileInput(
      targetType: input.targetType,
      target: normalizeWorkspaceTarget(input.targetType, input.target),
      defaultBranch: normalizeWorkspaceBranch(input.defaultBranch),
      writeBranch: normalizeWorkspaceBranch(input.writeBranch),
    );
    try {
      final workspace = await widget.workspaceProfileService.createProfile(
        normalizedInput,
        select: false,
      );
      final nextState = await widget.workspaceProfileService.loadState();
      if (!mounted) {
        return;
      }
      setState(() {
        _workspaceState = nextState;
      });
      await _refreshWorkspaceSwitcherState(nextState);
      await _switchToWorkspace(workspace);
    } on WorkspaceProfileException catch (error) {
      viewModel.showMessage(
        TrackerMessage.workspaceSwitchFailed(
          workspaceName: normalizedInput.target,
          reason: error.message,
        ),
      );
    }
  }
  Future<void> _openWorkspaceSwitcher(
    BuildContext context, {
    required bool compact,
  }) async {
    await _refreshWorkspaceSwitcherState();
    if (!mounted) {
      return;
    }
    if (!context.mounted) {
      return;
    }
    if (compact) {
      final content = _buildWorkspaceSwitcherContent(compact: true);
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        builder: (sheetContext) => SafeArea(
          child: Padding(
            padding: EdgeInsets.only(
              bottom: MediaQuery.of(sheetContext).viewInsets.bottom,
            ),
            child: content,
          ),
        ),
      );
      return;
    }
    if (_isDesktopWorkspaceSwitcherVisible) {
      _closeDesktopWorkspaceSwitcher();
      return;
    }
    final activeWorkspaceId = _workspaceState.activeWorkspaceId;
    _startDesktopWorkspaceSwitcherBrowserFocusMonitor();
    _cancelDesktopWorkspaceSwitcherBrowserFocusRequest();
    setState(() {
      _isDesktopWorkspaceSwitcherVisible = true;
      _desktopWorkspaceSwitcherProfileOrder = [
        for (final profile in _workspaceState.profiles) profile.id,
      ];
      _desktopWorkspaceSwitcherScrollSnapshot = kIsWeb
          ? browser_workspace_switcher_focus_monitor
                .captureBrowserViewportScrollSnapshot()
          : null;
      _requestedWorkspaceSwitcherRowFocusId = null;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_isDesktopWorkspaceSwitcherVisible) {
        return;
      }
      if (activeWorkspaceId != null) {
        browser_workspace_switcher_focus_monitor
            .syncBrowserWorkspaceSwitcherRowTabIndices(
              activeWorkspaceId: activeWorkspaceId,
            );
      }
      _workspaceSwitcherTriggerFocusNode.requestFocus();
      if (kIsWeb) {
        _requestDesktopWorkspaceSwitcherBrowserFocus(
          browserDesktopWorkspaceSwitcherTriggerSemanticsIdentifier,
        );
      }
    });
  }
  void _handleBrowserFocusOutsideDesktopSwitcher() {
    if (!mounted || !_isDesktopWorkspaceSwitcherVisible) {
      return;
    }
    _closeDesktopWorkspaceSwitcher(restoreTriggerFocus: false);
  }

  void _handleBrowserEscapeOnDesktopSwitcher() {
    if (!mounted || !_isDesktopWorkspaceSwitcherVisible) {
      return;
    }
    _closeDesktopWorkspaceSwitcher();
  }

  void _switchToBrowserBoundaryWorkspace(String key) {
    switch (key) {
      case 'Home':
        unawaited(_switchToBoundaryWorkspace(selectFirst: true));
      case 'End':
        unawaited(_switchToBoundaryWorkspace(selectFirst: false));
    }
  }

  void _handleBrowserWorkspaceSwitcherBoundaryKey(String key) {
    if (!mounted || !_isDesktopWorkspaceSwitcherVisible) {
      return;
    }
    _switchToBrowserBoundaryWorkspace(key);
  }

  void _startDesktopWorkspaceSwitcherBrowserFocusMonitor() {
    _stopDesktopWorkspaceSwitcherBrowserFocusMonitor();
    if (!kIsWeb) {
      return;
    }
    _desktopWorkspaceSwitcherBrowserFocusMonitor =
        browser_workspace_switcher_focus_monitor
            .createBrowserWorkspaceSwitcherFocusMonitorSubscription(
              onBrowserTab: _scheduleDesktopWorkspaceSwitcherBrowserBlurCheck,
              onBrowserFocusOutside: _handleBrowserFocusOutsideDesktopSwitcher,
              isFocusOwnerInsidePanel: _isDesktopWorkspaceSwitcherFocused,
              onBrowserEscape: _handleBrowserEscapeOnDesktopSwitcher,
              onBrowserBoundaryKey: _handleBrowserWorkspaceSwitcherBoundaryKey,
            );
  }
  void _stopDesktopWorkspaceSwitcherBrowserFocusMonitor() {
    _desktopWorkspaceSwitcherBrowserFocusMonitor?.cancel();
    _desktopWorkspaceSwitcherBrowserFocusMonitor = null;
  }
  void _scheduleDesktopWorkspaceSwitcherBrowserBlurCheck() {
    _cancelDesktopWorkspaceSwitcherBrowserBlurCheck();
    var attemptsRemaining = 6;
    void verifyFocus() {
      if (!mounted || !_isDesktopWorkspaceSwitcherVisible) {
        _cancelDesktopWorkspaceSwitcherBrowserBlurCheck();
        return;
      }
      final browserFocusWithinSwitcher =
          browser_workspace_switcher_focus_monitor
              .isBrowserFocusWithinWorkspaceSwitcher();
      if (!browserFocusWithinSwitcher ||
          !_isDesktopWorkspaceSwitcherFocused()) {
        _cancelDesktopWorkspaceSwitcherBrowserBlurCheck();
        _closeDesktopWorkspaceSwitcher(restoreTriggerFocus: false);
        return;
      }
      attemptsRemaining -= 1;
      if (attemptsRemaining <= 0) {
        _cancelDesktopWorkspaceSwitcherBrowserBlurCheck();
      }
    }
    _desktopWorkspaceSwitcherBrowserBlurCheckTimer = Timer.periodic(
      const Duration(milliseconds: 16),
      (_) => verifyFocus(),
    );
    Timer.run(verifyFocus);
  }
  void _cancelDesktopWorkspaceSwitcherBrowserBlurCheck() {
    _desktopWorkspaceSwitcherBrowserBlurCheckTimer?.cancel();
    _desktopWorkspaceSwitcherBrowserBlurCheckTimer = null;
  }
  bool _isBrowserFocusWithinWorkspaceSwitcher() {
    return kIsWeb &&
        browser_workspace_switcher_focus_monitor
            .isBrowserFocusWithinWorkspaceSwitcher();
  }
  bool _isDesktopWorkspaceSwitcherFocused() {
    if (_isBrowserFocusWithinWorkspaceSwitcher()) {
      return true;
    }
    return _workspaceSwitcherTriggerFocusNode.hasFocus ||
        _desktopWorkspaceSwitcherFocusScopeNode.hasFocus;
  }
  bool _shouldVerifyDesktopWorkspaceSwitcherFocus() =>
      mounted && _isDesktopWorkspaceSwitcherVisible;

  void _verifyDesktopWorkspaceSwitcherFocusAfterChange() {
    if (!_shouldVerifyDesktopWorkspaceSwitcherFocus()) {
      return;
    }
    if (_isDesktopWorkspaceSwitcherFocused()) {
      return;
    }
    _closeDesktopWorkspaceSwitcher(restoreTriggerFocus: false);
  }
  void _handleDesktopWorkspaceSwitcherFocusChange() {
    if (!kIsWeb || !_isDesktopWorkspaceSwitcherVisible) {
      return;
    }
    Timer.run(_verifyDesktopWorkspaceSwitcherFocusAfterChange);
  }
  void _requestDesktopWorkspaceSwitcherBrowserFocus(
    String semanticsIdentifier,
  ) {
    _cancelDesktopWorkspaceSwitcherBrowserFocusRequest();
    _desktopWorkspaceSwitcherBrowserFocusRequest =
        browser_workspace_switcher_focus_monitor
            .requestBrowserWorkspaceSwitcherFocus(
              semanticsIdentifier: semanticsIdentifier,
            );
  }
  void _cancelDesktopWorkspaceSwitcherBrowserFocusRequest() {
    _desktopWorkspaceSwitcherBrowserFocusRequest?.cancel();
    _desktopWorkspaceSwitcherBrowserFocusRequest = null;
  }
  void _closeDesktopWorkspaceSwitcher({bool restoreTriggerFocus = true}) {
    if (!_isDesktopWorkspaceSwitcherVisible) {
      return;
    }
    _stopDesktopWorkspaceSwitcherBrowserFocusMonitor();
    _cancelDesktopWorkspaceSwitcherBrowserFocusRequest();
    _cancelDesktopWorkspaceSwitcherBrowserBlurCheck();
    setState(() {
      _isDesktopWorkspaceSwitcherVisible = false;
      _desktopWorkspaceSwitcherProfileOrder = null;
      _desktopWorkspaceSwitcherScrollSnapshot = null;
      _requestedWorkspaceSwitcherRowFocusId = null;
    });
    if (!restoreTriggerFocus) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      final triggerContext = _workspaceSwitcherTriggerAnchorKey.currentContext;
      if (triggerContext != null) {
        FocusScope.of(
          triggerContext,
        ).requestFocus(_workspaceSwitcherTriggerFocusNode);
      } else {
        _workspaceSwitcherTriggerFocusNode.requestFocus();
      }
      if (kIsWeb) {
        _requestDesktopWorkspaceSwitcherBrowserFocus(
          browserDesktopWorkspaceSwitcherTriggerSemanticsIdentifier,
        );
      }
    });
  }
  Rect _resolveWorkspaceSwitcherDesktopPanelRect({
    required Size viewportSize,
    required EdgeInsets safePadding,
    Rect? overlayHostRect,
  }) {
    const horizontalMargin = 12.0;
    const topGap = 8.0;
    final availableWidth = math.max(
      0.0,
      viewportSize.width - (horizontalMargin * 2),
    );
    final panelWidth = availableWidth <= 360
        ? availableWidth
        : math.min(560.0, availableWidth);
    final triggerRect = _workspaceSwitcherTriggerRect();
    final anchoredRight = triggerRect == null || overlayHostRect == null
        ? viewportSize.width - horizontalMargin
        : triggerRect.right - overlayHostRect.left;
    final anchoredTop =
        ((triggerRect == null || overlayHostRect == null
            ? (safePadding.top + _desktopTopBarControlHeight)
            : triggerRect.bottom - overlayHostRect.top) +
        topGap);
    final maxLeft = math.max(
      horizontalMargin,
      viewportSize.width - horizontalMargin - panelWidth,
    );
    final left = (anchoredRight - panelWidth).clamp(horizontalMargin, maxLeft);
    final maxTop = math.max(
      safePadding.top + 8,
      viewportSize.height - safePadding.bottom - 24,
    );
    final top = anchoredTop.clamp(safePadding.top + 8, maxTop);
    return Rect.fromLTWH(left.toDouble(), top.toDouble(), panelWidth, 0);
  }
  Rect? _workspaceSwitcherOverlayHostRect() {
    final hostContext = _workspaceSwitcherOverlayHostKey.currentContext;
    if (hostContext == null) {
      return null;
    }
    final renderObject = hostContext.findRenderObject();
    if (renderObject is! RenderBox || !renderObject.hasSize) {
      return null;
    }
    final offset = renderObject.localToGlobal(Offset.zero);
    return offset & renderObject.size;
  }
  Rect? _desktopWorkspaceSwitcherPanelRect() {
    final hostRect = _workspaceSwitcherOverlayHostRect();
    if (hostRect == null || hostRect.width <= 24 || hostRect.height <= 24) {
      return null;
    }
    return _resolveWorkspaceSwitcherDesktopPanelRect(
      viewportSize: hostRect.size,
      safePadding: EdgeInsets.zero,
      overlayHostRect: hostRect,
    );
  }
  Rect? _workspaceSwitcherTriggerRect() {
    final triggerContext = _workspaceSwitcherTriggerAnchorKey.currentContext;
    if (triggerContext == null) {
      return null;
    }
    final renderObject = triggerContext.findRenderObject();
    if (renderObject is! RenderBox || !renderObject.hasSize) {
      return null;
    }
    final offset = renderObject.localToGlobal(Offset.zero);
    return offset & renderObject.size;
  }
  Future<void> _confirmAndDeleteWorkspaceFromSwitcher(
    BuildContext context,
    WorkspaceProfile workspace, {
    VoidCallback? closeSwitcher,
  }) async {
    final confirmed = await _confirmWorkspaceDeletion(context, workspace);
    if (!mounted || !confirmed) {
      return;
    }
    closeSwitcher?.call();
    await _deleteWorkspaceProfile(workspace);
  }
  VoidCallback? _workspaceSwitcherAccessibilityFocusLossHandler({
    required bool compact,
    required bool desktopVisible,
  }) {
    if (!shouldCloseDesktopWorkspaceSwitcherOnAccessibilityFocusLoss(
      compact: compact,
      isWeb: kIsWeb,
    )) {
      return null;
    }
    return () {
      if (!desktopVisible) {
        return;
      }
      _closeDesktopWorkspaceSwitcher(restoreTriggerFocus: false);
    };
  }

  Widget _buildWorkspaceSwitcherSheet(
    BuildContext sheetContext, {
    required bool compact,
    required bool desktopVisible,
  }) {
    final workspaceSwitcherState = _workspaceState.copyWith(
      profiles: _desktopWorkspaceSwitcherProfiles(),
    );
    final closeSwitcher = compact
        ? () => Navigator.of(sheetContext, rootNavigator: true).pop()
        : _closeDesktopWorkspaceSwitcher;
    final contentVisible = desktopVisible || compact;
    return Semantics(
      container: true,
      explicitChildNodes: true,
      identifier: browserWorkspaceSwitcherSemanticsIdentifier,
      label: AppLocalizations.of(sheetContext)!.workspaceSwitcher,
      onDidLoseAccessibilityFocus: _workspaceSwitcherAccessibilityFocusLossHandler(
        compact: compact,
        desktopVisible: desktopVisible,
      ),
      child: SizedBox(
        width: contentVisible ? null : 1,
        height: contentVisible ? null : 1,
        child: Offstage(
          offstage: !contentVisible,
          child: _WorkspaceSwitcherSheet(
            sheetKey: contentVisible
                ? const ValueKey('workspace-switcher-sheet')
                : null,
            exposeActiveSummarySemantics: true,
            viewModel: viewModel,
            workspaces: workspaceSwitcherState,
            authenticatedWorkspaceIds: _authenticatedWorkspaceIds,
            hostedWorkspaceAccessModes: _hostedWorkspaceAccessModes,
            localWorkspaceAvailability: _localWorkspaceAvailability,
            requestedFocusedWorkspaceId:
                _requestedWorkspaceSwitcherRowFocusId,
            focusRequestVersion: _workspaceSwitcherRowFocusRequestVersion,
            onSelectWorkspace: (workspace) {
              closeSwitcher();
              unawaited(_switchToWorkspace(workspace));
            },
            onRetryUnavailableLocalWorkspace: (workspace) {
              closeSwitcher();
              unawaited(_retryUnavailableLocalWorkspace(workspace));
            },
            onDeleteWorkspace: (workspace) {
              unawaited(
                _confirmAndDeleteWorkspaceFromSwitcher(
                  sheetContext,
                  workspace,
                  closeSwitcher: closeSwitcher,
                ),
              );
            },
            onAddWorkspace: (input) async {
              closeSwitcher();
              await _addWorkspaceProfile(input);
            },
            onMoveWorkspaceSelection: (step) =>
                unawaited(_switchToAdjacentWorkspace(step: step)),
            onSelectFirstWorkspace: () =>
                unawaited(_switchToBoundaryWorkspace(selectFirst: true)),
            onSelectLastWorkspace: () =>
                unawaited(_switchToBoundaryWorkspace(selectFirst: false)),
          ),
        ),
      ),
    );
  }

  Map<ShortcutActivator, VoidCallback> _desktopWorkspaceSwitcherShortcuts() {
    return <ShortcutActivator, VoidCallback>{
      const SingleActivator(LogicalKeyboardKey.escape):
          _closeDesktopWorkspaceSwitcher,
      const SingleActivator(LogicalKeyboardKey.arrowDown): () =>
          unawaited(_switchToAdjacentWorkspace(step: 1)),
      const SingleActivator(LogicalKeyboardKey.arrowUp): () =>
          unawaited(_switchToAdjacentWorkspace(step: -1)),
      const SingleActivator(LogicalKeyboardKey.home): () =>
          unawaited(_switchToBoundaryWorkspace(selectFirst: true)),
      const SingleActivator(LogicalKeyboardKey.end): () =>
          unawaited(_switchToBoundaryWorkspace(selectFirst: false)),
    };
  }

  bool _isWorkspaceSwitcherActivationKey(LogicalKeyboardKey logicalKey) {
    return logicalKey == LogicalKeyboardKey.space ||
        logicalKey == LogicalKeyboardKey.enter ||
        logicalKey == LogicalKeyboardKey.numpadEnter;
  }

  bool _isWorkspaceSwitcherPanelActivationEvent(KeyEvent event) =>
      event is KeyDownEvent || event is KeyRepeatEvent;

  KeyEventResult _handleWorkspaceSwitcherPanelKeyEvent(
    FocusNode node,
    KeyEvent event, {
    required bool desktopVisible,
  }) {
    if (!desktopVisible) {
      return KeyEventResult.ignored;
    }
    if (!node.hasPrimaryFocus) {
      return KeyEventResult.ignored;
    }
    if (!_isWorkspaceSwitcherPanelActivationEvent(event)) {
      return KeyEventResult.ignored;
    }
    if (!_isWorkspaceSwitcherActivationKey(event.logicalKey)) {
      return KeyEventResult.ignored;
    }
    _closeDesktopWorkspaceSwitcher();
    return KeyEventResult.handled;
  }

  Widget _buildWorkspaceSwitcherContent({
    required bool compact,
    bool desktopVisible = true,
  }) {
    final content = Builder(
      builder: (sheetContext) => _buildWorkspaceSwitcherSheet(
        sheetContext,
        compact: compact,
        desktopVisible: desktopVisible,
      ),
    );
    if (compact) {
      return content;
    }
    return CallbackShortcuts(
      bindings: desktopVisible
          ? _desktopWorkspaceSwitcherShortcuts()
          : const <ShortcutActivator, VoidCallback>{},
      child: FocusScope(
        node: _desktopWorkspaceSwitcherFocusScopeNode,
        autofocus: desktopVisible,
        canRequestFocus: desktopVisible,
        descendantsAreFocusable: desktopVisible,
        descendantsAreTraversable: desktopVisible,
        onKeyEvent: (node, event) => _handleWorkspaceSwitcherPanelKeyEvent(
          node,
          event,
          desktopVisible: desktopVisible,
        ),
        child: content,
      ),
    );
  }
  void _openWorkspaceOnboarding() {
    if (_showsWorkspaceOnboarding) {
      return;
    }
    setState(() {
      _showsWorkspaceOnboarding = true;
    });
  }
  void _closeWorkspaceOnboarding() {
    if (!_showsWorkspaceOnboarding ||
        _shouldShowWorkspaceOnboarding(_workspaceState)) {
      return;
    }
    setState(() {
      _showsWorkspaceOnboarding = false;
    });
  }
  Future<void> _switchToAdjacentWorkspace({required int step}) async {
    final profiles = _desktopWorkspaceSwitcherProfiles();
    if (!_isDesktopWorkspaceSwitcherVisible || profiles.length < 2) {
      return;
    }
    final activeWorkspaceId = _workspaceState.activeWorkspaceId;
    final currentIndex = activeWorkspaceId == null
        ? 0
        : profiles.indexWhere((profile) => profile.id == activeWorkspaceId);
    final safeCurrentIndex = currentIndex < 0 ? 0 : currentIndex;
    final nextIndex =
        (safeCurrentIndex + step + profiles.length) % profiles.length;
    await _switchToWorkspace(
      profiles[nextIndex],
      workspaceSwitcherFocusWorkspaceId: profiles[nextIndex].id,
    );
  }
  Future<void> _switchToBoundaryWorkspace({required bool selectFirst}) async {
    final profiles = _desktopWorkspaceSwitcherProfiles();
    if (!_isDesktopWorkspaceSwitcherVisible || profiles.isEmpty) {
      return;
    }
    final workspace = selectFirst ? profiles.first : profiles.last;
    await _switchToWorkspace(
      workspace,
      workspaceSwitcherFocusWorkspaceId: workspace.id,
    );
  }
  void _focusActiveWorkspaceSwitcherRowInBrowser(String activeWorkspaceId) {
    if (!mounted || !_isDesktopWorkspaceSwitcherVisible) {
      return;
    }
    browser_workspace_switcher_focus_monitor
        .syncBrowserWorkspaceSwitcherRowTabIndices(
          activeWorkspaceId: activeWorkspaceId,
        );
    _requestDesktopWorkspaceSwitcherBrowserFocus(
      browserWorkspaceSwitcherRowSemanticsIdentifier(activeWorkspaceId),
    );
  }

  void _requestActiveWorkspaceSwitcherRowFocus(String workspaceId) {
    setState(() {
      _requestedWorkspaceSwitcherRowFocusId = workspaceId;
      _workspaceSwitcherRowFocusRequestVersion += 1;
    });
    if (!kIsWeb) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _focusActiveWorkspaceSwitcherRowInBrowser(workspaceId),
    );
  }

  void _focusActiveWorkspaceSwitcherRow() {
    final activeWorkspaceId = _workspaceState.activeWorkspaceId;
    if (!_isDesktopWorkspaceSwitcherVisible || activeWorkspaceId == null) {
      return;
    }
    _requestActiveWorkspaceSwitcherRowFocus(activeWorkspaceId);
  }
  List<WorkspaceProfile> _desktopWorkspaceSwitcherProfiles() {
    final storedOrder = _desktopWorkspaceSwitcherProfileOrder;
    if (!_isDesktopWorkspaceSwitcherVisible ||
        storedOrder == null ||
        storedOrder.isEmpty) {
      return _workspaceState.profiles;
    }
    final profilesById = <String, WorkspaceProfile>{
      for (final profile in _workspaceState.profiles) profile.id: profile,
    };
    final orderedProfiles = <WorkspaceProfile>[
      for (final workspaceId in storedOrder)
        if (profilesById.containsKey(workspaceId))
          profilesById.remove(workspaceId)!,
    ];
    orderedProfiles.addAll(profilesById.values);
    return orderedProfiles;
  }
  void _openCreateIssue([CreateIssuePrefill? prefill]) {
    if (_isCreateIssueVisible) {
      return;
    }
    setState(() {
      _isCreateIssueVisible = true;
      _createIssuePrefill =
          prefill ?? CreateIssuePrefill(originSection: viewModel.section);
    });
  }
  void _closeCreateIssue() {
    if (!_isCreateIssueVisible) {
      return;
    }
    setState(() {
      _isCreateIssueVisible = false;
      _createIssuePrefill = null;
    });
  }
  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: viewModel,
      builder: (context, _) {
        return MaterialApp(
          onGenerateTitle: (context) => AppLocalizations.of(context)!.appTitle,
          debugShowCheckedModeBanner: false,
          theme: TrackStateTheme.light(),
          darkTheme: TrackStateTheme.dark(),
          themeMode: viewModel.themePreference == ThemePreference.dark
              ? ThemeMode.dark
              : ThemeMode.light,
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          home: !_workspaceProfilesReady
              ? WorkspaceInitializationView(viewModel: viewModel)
              : _showsWorkspaceOnboarding
              ? _pendingWorkspaceRestoreFailure != null &&
                        _workspaceState.hasProfiles
                    ? _WorkspaceRestoreLandingView(
                        viewModel: viewModel,
                        workspaces: _workspaceState,
                        authenticatedWorkspaceIds: _authenticatedWorkspaceIds,
                        hostedWorkspaceAccessModes: _hostedWorkspaceAccessModes,
                        localWorkspaceAvailability: _localWorkspaceAvailability,
                        onSelectWorkspace: _switchToWorkspace,
                        onRetryUnavailableLocalWorkspace:
                            _retryUnavailableLocalWorkspace,
                        onDeleteWorkspace: _deleteWorkspaceProfile,
                        onAddWorkspace: _addWorkspaceProfile,
                        onMoveWorkspaceSelection: (step) =>
                            unawaited(_switchToAdjacentWorkspace(step: step)),
                        onSelectFirstWorkspace: () => unawaited(
                          _switchToBoundaryWorkspace(selectFirst: true),
                        ),
                        onSelectLastWorkspace: () => unawaited(
                          _switchToBoundaryWorkspace(selectFirst: false),
                        ),
                      )
                    : _WorkspaceOnboardingScreen(
                        canCancel: _workspaceState.hasProfiles,
                        canBrowseHostedRepositories:
                            viewModel.canBrowseHostedRepositories,
                        directoryPicker: widget.workspaceDirectoryPicker,
                        localWorkspaceOnboardingService:
                            widget.localWorkspaceOnboardingService ??
                            createLocalWorkspaceOnboardingService(),
                        loadHostedRepositories:
                            viewModel.canBrowseHostedRepositories
                            ? viewModel.loadAccessibleHostedRepositories
                            : null,
                        onCancel: _workspaceState.hasProfiles
                            ? _closeWorkspaceOnboarding
                            : null,
                        onOpenLocalWorkspace:
                            ({
                              required String repositoryPath,
                              required String displayName,
                              required String defaultBranch,
                              required String writeBranch,
                            }) => _switchToLocalRepositoryWithProfile(
                              repositoryPath: repositoryPath,
                              defaultBranch: defaultBranch,
                              writeBranch: writeBranch,
                              displayName: displayName,
                            ),
                        onOpenHostedWorkspace: _switchToHostedRepository,
                      )
              : _TrackerHome(
                  viewModel: viewModel,
                  workspaces: _workspaceState,
                  authenticatedWorkspaceIds: _authenticatedWorkspaceIds,
                  localWorkspaceAvailability: _localWorkspaceAvailability,
                  workspaceSwitcherTriggerKey:
                      _workspaceSwitcherTriggerAnchorKey,
                  workspaceSwitcherTriggerFocusNode:
                      _workspaceSwitcherTriggerFocusNode,
                  desktopSearchFocusNode: _desktopSearchFocusNode,
                  desktopSettingsFocusNode: _desktopSettingsFocusNode,
                  workspaceSwitcherOverlayHostKey:
                      _workspaceSwitcherOverlayHostKey,
                  isCreateIssueVisible: _isCreateIssueVisible,
                  isDesktopWorkspaceSwitcherVisible:
                      _isDesktopWorkspaceSwitcherVisible,
                  desktopWorkspaceSwitcherPanelRect:
                      _desktopWorkspaceSwitcherPanelRect(),
                  desktopWorkspaceSwitcherContent:
                      _buildWorkspaceSwitcherContent(
                        compact: false,
                        desktopVisible: _isDesktopWorkspaceSwitcherVisible,
                      ),
                  onOpenCreateIssue: _openCreateIssue,
                  onOpenWorkspaceSwitcher: _openWorkspaceSwitcher,
                  onCloseDesktopWorkspaceSwitcher:
                      _closeDesktopWorkspaceSwitcher,
                  onCloseCreateIssue: _closeCreateIssue,
                  createIssuePrefill: _createIssuePrefill,
                  onOpenWorkspaceOnboarding: _openWorkspaceOnboarding,
                  canOpenWorkspaceOnboarding:
                      !kIsWeb && widget.repository == null,
                  onApplyLocalGitConfiguration: _switchToLocalRepository,
                  onApplyHostedConfiguration: _switchToLastHostedRepository,
                  onSelectWorkspace: _selectWorkspaceProfile,
                  onDeleteWorkspace: _deleteWorkspaceProfile,
                  onMoveWorkspaceSelection: (step) =>
                      unawaited(_switchToAdjacentWorkspace(step: step)),
                  onFocusActiveWorkspaceSwitcherRow:
                      _focusActiveWorkspaceSwitcherRow,
                  workspaceRestoreFailure: _pendingWorkspaceRestoreFailure,
                  onRetryStartupRecovery: _retryStartupRecovery,
                  onRetryWorkspaceRestore: _retryWorkspaceRestore,
                  attachmentPicker: widget.attachmentPicker,
                ),
        );
      },
    );
  }
}
