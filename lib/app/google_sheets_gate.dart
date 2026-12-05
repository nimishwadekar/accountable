import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../config/accountable_config.dart';
import '../data/data.dart';
import 'app_shell.dart';
import 'daily_history_rebuild_dialog.dart';
import 'pages/app_pages.dart';
import 'google_sign_in_button.dart';
import 'theme/design_tokens.dart';

class GoogleSheetsGate extends StatefulWidget {
  const GoogleSheetsGate({
    super.key,
    required this.config,
    this.textScale = 1,
    this.onTextScaleChanged,
  });

  final AccountableConfig config;
  final double textScale;
  final ValueChanged<double>? onTextScaleChanged;

  @override
  State<GoogleSheetsGate> createState() => _GoogleSheetsGateState();
}

enum _GateState {
  configurationRequired,
  restoringSignIn,
  signedOut,
  signingIn,
  authorizingSheets,
  awaitingSheetsConsent,
  awaitingFileGrant,
  loadingData,
  error,
  ready,
}

class _GoogleSheetsGateState extends State<GoogleSheetsGate> {
  late final GoogleAuthService _authService;
  StreamSubscription<AccountableGoogleAccount>? _eventsSubscription;
  Completer<AccountableGoogleAccount?>? _silentSignInCompleter;
  String? _error;
  String? _outboxError;
  String? _historyRepairError;
  bool _historyRepairDialogOpen = false;
  DataValidationFailure? _dataFailure;
  _GateState _state = _GateState.restoringSignIn;
  AccountableGoogleAccount? _account;
  AppDataRepository? _repository;
  AppDataRepository? _pendingOnlineRepository;
  StartupDataRepository? _startupRepository;
  final FormSnapshotStore _formSnapshotStore =
      SharedPreferencesFormSnapshotStore();
  final DataSnapshotStore _dataSnapshotStore =
      SharedPreferencesDataSnapshotStore();
  final TransactionOutboxStore _outboxStore =
      SharedPreferencesTransactionOutboxStore();
  Future<AppDataSnapshot> Function()? _rebuildDailyTables;
  Future<AppDataSnapshot> Function(DateTime startDate)? _rebuildNetWorth;
  Future<AppDataSnapshot> Function({bool forceReload, bool repairHistory})?
  _reconcileDailyTables;
  Future<void> Function()? _refreshFormSnapshot;
  final TransactionWriteCoordinator _writeCoordinator =
      const TransactionWriteCoordinator();
  late final TransactionOutboxSynchronizer _outboxSynchronizer =
      TransactionOutboxSynchronizer(
        outbox: _outboxStore,
        writeCoordinator: _writeCoordinator,
      );
  bool _connectionInProgress = false;
  bool _onlineTransitionRequested = false;
  bool _transactionFormActive = false;
  bool _connectAttemptedAfterPick = false;
  int _connectionGeneration = 0;
  final Stopwatch _startupStopwatch = Stopwatch()..start();

  @override
  void initState() {
    super.initState();
    _logTiming('gate initialized');
    _authService = GoogleAuthService(config: widget.config);
    _eventsSubscription = _authService.authenticationEvents.listen(
      (event) {
        final completer = _silentSignInCompleter;
        _logTiming('Google sign-in event received');
        if (completer != null && !completer.isCompleted) {
          completer.complete(event);
          return;
        }
        unawaited(_finishSignIn(event));
      },
      onError: (Object error) {
        final completer = _silentSignInCompleter;
        if (completer != null && !completer.isCompleted) {
          if (_isBenignAuthenticationError(error)) {
            completer.complete(null);
          } else {
            completer.completeError(error);
          }
          return;
        }
        if (_isBenignAuthenticationError(error)) return;
        if (mounted) {
          setState(() {
            _state = _GateState.error;
            _error = error.toString();
          });
        }
      },
    );
    unawaited(_loadCachedStartupData());
    _initialize();
  }

  @override
  void dispose() {
    _eventsSubscription?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_dataFailure != null) {
      return DataValidationPage(failure: _dataFailure!, onReload: _retry);
    }
    if (_repository != null) {
      return AppShell(
        dataRepository: _repository!,
        migrationAssistance: widget.config.migrationAssistance,
        onFinalizeMigrationTransactions: widget.config.migrationAssistance
            ? _finalizeMigrationTransactions
            : null,
        onMigrateTransactions: widget.config.migrationAssistance
            ? _migrateTransactions
            : null,
        onRebuildDailyTables: _rebuildDailyTables,
        onReconcileDailyTables: _reconcileDailyTables,
        onRefreshFormSnapshot: _refreshFormSnapshot,
        onRebuildNetWorth: _rebuildNetWorth,
        textScale: widget.textScale,
        onTextScaleChanged: widget.onTextScaleChanged,
      );
    }
    if (_startupRepository != null) {
      final backgroundSignIn = switch (_state) {
        _GateState.restoringSignIn ||
        _GateState.signingIn ||
        _GateState.authorizingSheets ||
        _GateState.loadingData => true,
        _ => false,
      };
      return AppShell(
        dataRepository: _startupRepository!,
        restrictedStartup: true,
        backgroundSyncing: backgroundSignIn,
        startupConnectionAction: _transactionFormActive || backgroundSignIn
            ? null
            : _state == _GateState.awaitingSheetsConsent
            ? _buildGrantSheetsButton()
            : _pendingOnlineRepository == null &&
                  widget.config.hasConfiguredGoogleSheets
            ? _buildSignInButton(label: 'Sign in to sync')
            : null,
        startupError: backgroundSignIn ? null : _outboxError,
        onRetryOutbox: !backgroundSignIn && _pendingOnlineRepository != null
            ? _retryOutbox
            : null,
        onTransactionFormActiveChanged: _handleTransactionFormActiveChanged,
        migrationAssistance: widget.config.migrationAssistance,
        onRebuildDailyTables: _rebuildDailyTables,
        onReconcileDailyTables: _reconcileDailyTables,
        onRefreshFormSnapshot: _refreshFormSnapshot,
        onRebuildNetWorth: _rebuildNetWorth,
        textScale: widget.textScale,
        onTextScaleChanged: widget.onTextScaleChanged,
      );
    }

    final configured = widget.config.hasConfiguredGoogleSheets;

    return Scaffold(
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(AppSpacing.xl),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Icon(
                      Icons.account_balance_outlined,
                      size: 48,
                      color: AppColors.navy,
                    ),
                    const SizedBox(height: AppSpacing.md),
                    Text(
                      'Connect Accountable',
                      style: Theme.of(context).textTheme.headlineSmall,
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: AppSpacing.sm),
                    Text(_message, textAlign: TextAlign.center),
                    if (!configured) ...[
                      const SizedBox(height: AppSpacing.md),
                      Text(
                        'Update assets/config.json with your Google client ID, spreadsheet ID, allowed email, OAuth origin, and Sheets scope.',
                        textAlign: TextAlign.center,
                      ),
                    ],
                    if (_error != null) ...[
                      const SizedBox(height: AppSpacing.md),
                      Text(
                        _error!,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                        textAlign: TextAlign.center,
                      ),
                    ],
                    const SizedBox(height: AppSpacing.lg),
                    if (!configured)
                      const SizedBox.shrink()
                    else
                      _buildAction(context),
                    if (_error != null) ...[
                      const SizedBox(height: AppSpacing.sm),
                      TextButton(onPressed: _retry, child: const Text('Retry')),
                    ],
                    if (_account != null && _repository == null) ...[
                      const SizedBox(height: AppSpacing.sm),
                      TextButton(
                        onPressed: _switchAccount,
                        child: const Text('Use a different Google account'),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildAction(BuildContext context) {
    return switch (_state) {
      _GateState.restoringSignIn ||
      _GateState.signingIn ||
      _GateState.authorizingSheets ||
      _GateState.loadingData => Column(
        children: [
          const CircularProgressIndicator(),
          const SizedBox(height: AppSpacing.md),
          Text(_message, textAlign: TextAlign.center),
        ],
      ),
      _GateState.awaitingSheetsConsent => _buildGrantSheetsButton(),
      _GateState.awaitingFileGrant => _buildChooseSpreadsheetButton(),
      _GateState.configurationRequired ||
      _GateState.signedOut ||
      _GateState.error ||
      _GateState.ready => _buildSignInButton(),
    };
  }

  Widget _buildSignInButton({String label = 'Sign in with Google'}) =>
      buildGoogleSignInButton(
        onPressed: _signIn,
        initialize: _authService.initialize,
        label: label,
      );

  Widget _buildGrantSheetsButton() => FilledButton.icon(
    onPressed: _grantSheetsAccess,
    icon: const Icon(Icons.lock_open_outlined),
    label: const Text('Grant Sheets access'),
  );

  Widget _buildChooseSpreadsheetButton() => FilledButton.icon(
    onPressed: _chooseSpreadsheet,
    icon: const Icon(Icons.table_chart_outlined),
    label: const Text('Choose Spreadsheet'),
  );

  /// Opens Google's spreadsheet picker so the user can connect the
  /// configured spreadsheet to the app — the one-time per-file grant for
  /// the drive.file scope. Selecting the file in Google's own dialog
  /// records the grant, so the sign-in retry afterwards just works.
  Future<void> _chooseSpreadsheet() async {
    final account = _account;
    if (account == null) return;
    final appId = widget.config.googleCloudProjectNumber;
    if (appId == null) {
      setState(() {
        _error =
            'The Google client ID in assets/config.json does not start with '
            'a Cloud project number, so the spreadsheet picker cannot be '
            'opened.';
      });
      return;
    }
    try {
      final token = await _authService.authorizeSheets(account);
      final selection = await openSpreadsheetPicker(
        accessToken: token,
        appId: appId,
        developerKey: widget.config.pickerApiKey,
        title: 'Connect your Accountable spreadsheet',
      );
      if (!mounted || selection == null) return;
      if (selection.id != widget.config.spreadsheetId) {
        _logTiming(
          'picked spreadsheet "${selection.name}" which does not match config',
        );
        setState(() {
          _error =
              'That spreadsheet ("${selection.name}") is not the one this '
              'app is configured for. Choose the spreadsheet configured in '
              'assets/config.json.';
        });
        return;
      }
      _logTiming('spreadsheet connected; retrying data load');
      setState(() => _error = null);
      _connectAttemptedAfterPick = true;
      await _finishSignIn(account);
    } on SheetsAuthorizationRequiredException {
      if (!mounted) return;
      setState(() {
        _state = _GateState.awaitingSheetsConsent;
        _error = null;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = error.toString());
    }
  }

  void _logTiming(String message) {
    if (!kDebugMode) return;
    debugPrint(
      '[Accountable startup] ${_startupStopwatch.elapsedMilliseconds}ms — $message',
    );
  }

  String get _message {
    if (!widget.config.hasConfiguredGoogleSheets) {
      return 'Add the Google OAuth client ID, spreadsheet ID, and allowed email in assets/config.json.';
    }
    return switch (_state) {
      _GateState.restoringSignIn => 'Restoring your Google session…',
      _GateState.signingIn => 'Signing in to Google…',
      _GateState.authorizingSheets => 'Checking Sheets access…',
      _GateState.loadingData => 'Loading your financial data…',
      _GateState.awaitingSheetsConsent =>
        'Authorize Sheets access for your account to continue.',
      _GateState.awaitingFileGrant =>
        'Accountable can only access the spreadsheet you connect to it. '
            'Connect the spreadsheet configured for this app to continue.',
      _GateState.signedOut || _GateState.error || _GateState.ready =>
        'Sign in with your authorized Google account to continue.',
      _GateState.configurationRequired => 'Add the Google OAuth client ID, spreadsheet ID, and allowed email in assets/config.json.',
    };
  }

  bool _isCurrentConnection(int generation) =>
      mounted && generation == _connectionGeneration;

  Future<void> _loadCachedStartupData() async {
    final generation = _connectionGeneration;
    try {
      // Prefer the full cached dataset: it paints the entire app — ledger,
      // daily history, everything — instantly while Sheets syncs. The form
      // snapshot remains the fallback for a first launch or a cache that no
      // longer parses.
      AppDataSnapshot? cachedData;
      var hasFullLedger = false;
      final record = await _dataSnapshotStore.read();
      if (record != null) {
        try {
          cachedData = record.toDataSnapshot();
          hasFullLedger = true;
          _logTiming('loaded full cached dataset');
        } catch (error) {
          if (kDebugMode) {
            debugPrint('[Accountable startup cache] $error');
          }
        }
      }
      cachedData ??= (await _formSnapshotStore.read())?.toDataSnapshot();
      if (cachedData == null || !mounted) return;
      final pending = await _outboxStore.read();
      final pendingTransactions = [
        for (final item in pending) item.transaction,
      ];
      final startupData = withAdditionalTransactions(
        cachedData,
        pendingTransactions,
      );
      if (!_isCurrentConnection(generation) || _repository != null) return;
      setState(() {
        _startupRepository = StartupDataRepository(
          snapshot: startupData,
          outbox: _outboxStore,
          hasFullLedger: hasFullLedger,
        );
      });
    } catch (error) {
      if (kDebugMode) debugPrint('[Accountable startup cache] $error');
    }
  }

  Future<void> _initialize() async {
    _logTiming('starting authentication initialization');
    final scenario = widget.config.debugStartupScenario;
    if (scenario == StartupScenario.delayAutoSignIn ||
        scenario == StartupScenario.delayAndAutoSignInFailure) {
      await Future<void>.delayed(const Duration(seconds: 10));
    }
    if (scenario == StartupScenario.autoSignInFailure ||
        scenario == StartupScenario.delayAndAutoSignInFailure) {
      if (mounted) {
        setState(() {
          _state = _GateState.error;
          _error = 'Debug startup scenario: automatic sign-in failed.';
        });
      }
      return;
    }
    if (!widget.config.hasConfiguredGoogleSheets) {
      if (mounted) {
        setState(() => _state = _GateState.configurationRequired);
      }
      return;
    }
    final completer = Completer<AccountableGoogleAccount?>();
    _silentSignInCompleter = completer;
    if (mounted) {
      setState(() {
        _state = _GateState.restoringSignIn;
        _error = null;
      });
    }
    try {
      // A persisted session (remembered account plus its Sheets token)
      // restores without One Tap: a still-valid token costs no Google
      // round trips at all, and an expired one renews through a single
      // strictly silent token request. One Tap only runs when there is
      // nothing to restore.
      final restored = await _authService.restorePersistedSession();
      if (!mounted || _account != null) return;
      if (restored != null) {
        _logTiming('restored persisted Google session');
        await _finishSignIn(restored);
        return;
      }
      _logTiming('no persisted session to restore; trying silent sign-in');
      final attempt = await _authService.attemptSilentAuthentication();
      _logTiming(
        attempt == null
            ? 'silent authentication started asynchronously'
            : 'silent authentication future returned',
      );
      final account = attempt == null
          ? await completer.future.timeout(
              const Duration(seconds: 5),
              onTimeout: () => null,
            )
          : await attempt.timeout(
              const Duration(seconds: 5),
              onTimeout: () => null,
            );
      if (!mounted || _account != null) return;
      if (account == null) {
        _logTiming('silent authentication did not restore an account');
        setState(() => _state = _GateState.signedOut);
      } else {
        _logTiming('Google account restored');
        await _finishSignIn(account);
      }
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _state = _GateState.error;
        _error = _isBenignAuthenticationError(error) ? null : error.toString();
      });
    } finally {
      if (identical(_silentSignInCompleter, completer)) {
        _silentSignInCompleter = null;
      }
    }
  }

  Future<void> _signIn() async {
    setState(() {
      _state = _GateState.signingIn;
      _error = null;
    });
    try {
      final account = await _authService.authenticate();
      await _finishSignIn(account, interactiveConsent: true);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _state = _GateState.error;
        _error = _isBenignAuthenticationError(error) ? null : error.toString();
      });
    }
  }

  Future<void> _grantSheetsAccess() async {
    final account = _account;
    if (account == null) return;
    setState(() {
      _state = _GateState.authorizingSheets;
      _error = null;
    });
    await _finishSignIn(account, interactiveConsent: true);
  }

  Future<void> _finishSignIn(
    AccountableGoogleAccount account, {
    bool interactiveConsent = false,
  }) async {
    if (!mounted || _repository != null || _connectionInProgress) return;
    final generation = _connectionGeneration;
    _connectionInProgress = true;
    setState(() {
      _account = account;
      _state = _GateState.authorizingSheets;
      _error = null;
    });
    try {
      _authService.validateAllowedAccount(account);
      _logTiming(
        interactiveConsent
            ? 'starting interactive Sheets authorization'
            : 'starting silent Sheets authorization',
      );
      if (!interactiveConsent &&
          widget.config.debugStartupScenario ==
              StartupScenario.sheetsAuthorizationFailure) {
        throw const GoogleAuthException(
          'Debug startup scenario: Sheets authorization failed.',
        );
      }
      if (interactiveConsent) {
        await _authService.authorizeSheetsInteractively(account);
      } else {
        await _authService.authorizeSheets(account);
      }
      if (!_isCurrentConnection(generation)) return;
      _logTiming('Sheets authorization completed');
      setState(() => _state = _GateState.loadingData);
      final api = GoogleSheetsApi(
        spreadsheetId: widget.config.spreadsheetId,
        accessTokenProvider: ({forceRefresh = false}) =>
            _authService.authorizeSheets(account, forceRefresh: forceRefresh),
      );
      final repository = GoogleSheetsAppDataRepository(
        api,
        migrationAssistance: widget.config.migrationAssistance,
      );
      // Launch-time daily maintenance. The common path reuses the snapshot
      // the app already loaded (the outbox flush keeps the cache current when
      // it uploads anything) and runs the cheap append-only catch-up, so a
      // steady-state launch costs no extra downloads and no full recompute.
      // [repairHistory] requests the full reconcile pass, which corrects
      // existing rows after backdated writes; [forceReload] re-reads the
      // spreadsheet first for user-initiated refreshes.
      _reconcileDailyTables = ({forceReload = false, repairHistory = false}) =>
          _writeCoordinator.run(() async {
            final baseData = forceReload
                ? await repository.reload()
                : await repository.load();
            final maintenance = DailyMaintenanceService(
              client: api,
              data: baseData,
            );
            try {
              final DailyMaintenanceResult result;
              if (repairHistory) {
                result = await maintenance.reconcile();
              } else {
                result = await maintenance.catchUp(
                  yesterday: DateTime.now().subtract(const Duration(days: 1)),
                );
              }
              // An append-only pass that could not fully describe the stored
              // tail falls back to a reload instead of adopting a partial view.
              final reconciledData = result.changed
                  ? (result.adoptable
                        ? await repository.adoptDailyTables(result)
                        : await repository.reload())
                  : baseData;
              await _formSnapshotStore.write(
                FormSnapshot.fromData(reconciledData, dataSource: 'sheets'),
              );
              await _dataSnapshotStore.write(
                DataSnapshotRecord.fromData(
                  reconciledData,
                  dataSource: 'sheets',
                ),
              );
              return reconciledData;
            } finally {
              maintenance.close();
            }
          });
      _refreshFormSnapshot = () => _writeCoordinator.run(() async {
        final latestData = await repository.reload();
        await _formSnapshotStore.write(
          FormSnapshot.fromData(latestData, dataSource: 'sheets'),
        );
        await _dataSnapshotStore.write(
          DataSnapshotRecord.fromData(latestData, dataSource: 'sheets'),
        );
      });
      _logTiming('loading initial Sheets snapshot');
      await repository.load();
      if (!_isCurrentConnection(generation)) return;
      _logTiming('initial Sheets snapshot loaded');
      _connectAttemptedAfterPick = false;
      if (widget.config.debugStartupScenario ==
          StartupScenario.dataLoadFailure) {
        throw const DataLoadException(
          tableName: 'Debug startup',
          message: 'Debug startup scenario: data loading failed.',
        );
      }
      _logTiming(
        'initial Sheets snapshot validated; deferring reconciliation until synchronization',
      );
      _pendingOnlineRepository = repository;
      _rebuildDailyTables = () => _writeCoordinator.run(() async {
        final latestData = await repository.reload();
        final maintenance = DailyMaintenanceService(
          client: api,
          data: latestData,
        );
        try {
          final result = await maintenance.rebuild();
          return await repository.adoptDailyTables(result);
        } finally {
          maintenance.close();
        }
      });
      _rebuildNetWorth = (startDate) => _writeCoordinator.run(() async {
        // The valuation append that triggered this pass already adopted into
        // the repository cache, so the pass starts from it; its rewritten
        // net-worth rows are adopted the same way. Valuation saves therefore
        // cost no full spreadsheet downloads.
        final latestData = await repository.load();
        final maintenance = DailyMaintenanceService(
          client: api,
          data: latestData,
        );
        try {
          final result = await maintenance.rebuildNetWorth(
            startDate: startDate,
          );
          return result.changed
              ? await repository.adoptDailyTables(result)
              : latestData;
        } finally {
          maintenance.close();
        }
      });
      var transitionedOnline = false;
      if (!_transactionFormActive) {
        transitionedOnline = await _synchronizeOutboxAndTransition(
          repository,
          generation: generation,
        );
      }
      if (!_isCurrentConnection(generation)) return;
      if (!transitionedOnline) setState(() => _state = _GateState.ready);
      if (_historyRepairError != null) {
        unawaited(_promptDailyHistoryRebuild(generation: generation));
      }
      _logTiming('app startup finished');
    } on SheetsAuthorizationRequiredException {
      if (!_isCurrentConnection(generation)) return;
      _logTiming('Sheets authorization requires consent');
      setState(() => _state = _GateState.awaitingSheetsConsent);
    } on SpreadsheetAccessDeniedException {
      // The per-file grant for the configured spreadsheet is missing (or
      // was revoked): offer the picker so the user can connect it.
      if (!_isCurrentConnection(generation)) return;
      _logTiming('spreadsheet access denied; awaiting file connection');
      setState(() {
        _state = _GateState.awaitingFileGrant;
        // A denial right after a successful, matching pick means Google
        // did not record the grant — surface the likely causes instead of
        // silently offering the picker again.
        _error = _connectAttemptedAfterPick
            ? 'Google did not record access to the selected spreadsheet. '
                  'Check that the Google Picker API is enabled for the '
                  'Cloud project, that the client ID in assets/config.json '
                  'belongs to that project, and that the app is not '
                  'revoked in your Google Account settings — then choose '
                  'the spreadsheet again.'
            : null;
      });
    } on DataValidationFailure catch (failure) {
      if (!_isCurrentConnection(generation)) return;
      setState(() {
        _dataFailure = failure;
        _state = _GateState.error;
      });
    } catch (error) {
      if (!_isCurrentConnection(generation)) return;
      _logTiming('connection failed: $error');
      if (_pendingOnlineRepository != null) {
        _outboxError = error.toString();
      }
      setState(() {
        _state = _GateState.error;
        _error = error.toString();
      });
    } finally {
      // Always release the connection guard, even when the connection
      // generation moved on: a wedged guard would silently swallow every
      // later sign-in event (the button would appear to do nothing).
      _connectionInProgress = false;
      if (generation == _connectionGeneration) {
        _resumeRequestedOnlineTransition();
      }
    }
  }

  Future<List<Transaction>> _flushPendingTransactions(
    AppDataRepository repository, {
    bool allowUncertainRetry = false,
  }) => _outboxSynchronizer.flush(
    repository,
    allowUncertainRetry: allowUncertainRetry,
  );

  Future<MigrationBatchStatus> _finalizeMigrationTransactions() async {
    final repository = _repository;
    if (repository is! GoogleSheetsAppDataRepository) {
      throw StateError('A writable Google Sheets connection is required.');
    }
    return _writeCoordinator.run(
      () => repository.finalizeMigrationTransactions(),
    );
  }

  Future<MigrationExecutionResult> _migrateTransactions() async {
    final repository = _repository;
    if (repository is! GoogleSheetsAppDataRepository) {
      throw StateError('A writable Google Sheets connection is required.');
    }
    return _writeCoordinator.run(() => repository.migrateTransactionsToMain());
  }

  void _handleTransactionFormActiveChanged(bool active) {
    if (!mounted) return;
    setState(() => _transactionFormActive = active);
    if (!active && _pendingOnlineRepository != null && _repository == null) {
      if (_connectionInProgress) {
        _onlineTransitionRequested = true;
        return;
      }
      unawaited(_completeOnlineTransition());
    }
  }

  void _resumeRequestedOnlineTransition() {
    if (!_onlineTransitionRequested) return;
    _onlineTransitionRequested = false;
    if (_pendingOnlineRepository != null &&
        _repository == null &&
        !_transactionFormActive) {
      unawaited(_completeOnlineTransition());
    }
  }

  Future<bool> _synchronizeOutboxAndTransition(
    AppDataRepository repository, {
    required int generation,
    bool allowUncertainRetry = false,
  }) async {
    _historyRepairError = null;
    while (_isCurrentConnection(generation) && !_transactionFormActive) {
      final flushed = await _flushPendingTransactions(
        repository,
        allowUncertainRetry: allowUncertainRetry,
      );
      if (!_isCurrentConnection(generation) || _transactionFormActive) {
        return false;
      }
      final reconcile = _reconcileDailyTables;
      final AppDataSnapshot data;
      if (reconcile == null) {
        data = await repository.reload();
      } else {
        // Outbox uploads are the only source changes this session did not
        // already see. Anything dated within the processed range needs the
        // full repair pass; future-dated entries are covered by catch-up.
        final checkpoint = (await repository.load()).dailyProcessedThrough;
        final repairHistory = flushed.any(
          (transaction) =>
              checkpoint == null || !transaction.date.isAfter(checkpoint),
        );
        try {
          data = await reconcile(repairHistory: repairHistory);
        } on DailyHistoryRebuildRequiredException catch (error) {
          _historyRepairError = error.toString();
          return false;
        }
      }
      if (!_isCurrentConnection(generation) || _transactionFormActive) {
        return false;
      }
      if (reconcile == null) {
        await _formSnapshotStore.write(
          FormSnapshot.fromData(data, dataSource: 'sheets'),
        );
        await _dataSnapshotStore.write(
          DataSnapshotRecord.fromData(data, dataSource: 'sheets'),
        );
      }
      if (!_isCurrentConnection(generation) || _transactionFormActive) {
        return false;
      }
      final transitioned = await _writeCoordinator.run(() async {
        if (!_isCurrentConnection(generation) || _transactionFormActive) {
          return false;
        }
        final pending = await _outboxStore.read();
        if (pending.isNotEmpty || _transactionFormActive) return false;
        setState(() {
          _repository = repository;
          _pendingOnlineRepository = null;
          _startupRepository = null;
          _outboxError = null;
          _state = _GateState.ready;
        });
        return true;
      });
      if (transitioned || _transactionFormActive) return transitioned;
      // A transaction was queued while synchronization was in flight.
      // Re-read and upload it before switching the shell to online data.
    }
    return false;
  }

  Future<void> _completeOnlineTransition() async {
    final repository = _pendingOnlineRepository;
    if (repository == null || _repository != null || _connectionInProgress) {
      return;
    }
    final generation = _connectionGeneration;
    _connectionInProgress = true;
    try {
      await _synchronizeOutboxAndTransition(repository, generation: generation);
    } catch (error) {
      if (!_isCurrentConnection(generation)) return;
      setState(() => _outboxError = error.toString());
    } finally {
      if (generation == _connectionGeneration) {
        _connectionInProgress = false;
        _resumeRequestedOnlineTransition();
      }
    }
    if (_isCurrentConnection(generation) && _historyRepairError != null) {
      await _promptDailyHistoryRebuild(generation: generation);
    }
  }

  Future<void> _retryOutbox() async {
    final repository = _pendingOnlineRepository;
    if (repository == null || _connectionInProgress || _transactionFormActive) {
      return;
    }
    final generation = _connectionGeneration;
    setState(() => _outboxError = null);
    try {
      _connectionInProgress = true;
      await _synchronizeOutboxAndTransition(
        repository,
        generation: generation,
        allowUncertainRetry: true,
      );
    } catch (error) {
      if (!_isCurrentConnection(generation)) return;
      setState(() => _outboxError = error.toString());
    } finally {
      if (generation == _connectionGeneration) {
        _connectionInProgress = false;
        _resumeRequestedOnlineTransition();
      }
    }
    if (_isCurrentConnection(generation) && _historyRepairError != null) {
      await _promptDailyHistoryRebuild(generation: generation);
    }
  }

  /// Offers the explicit daily-tables rebuild when reconciliation reports that
  /// stored history lacks a baseline, then resumes the online transition so the
  /// app reloads the rebuilt tables.
  Future<void> _promptDailyHistoryRebuild({required int generation}) async {
    if (_historyRepairDialogOpen || !mounted) return;
    final rebuild = _rebuildDailyTables;
    final message = _historyRepairError;
    if (rebuild == null || message == null) return;
    _historyRepairDialogOpen = true;
    try {
      final rebuilt = await showDailyHistoryRebuildDialog(
        context: context,
        message: message,
        onRebuild: rebuild,
      );
      if (!rebuilt || !_isCurrentConnection(generation)) return;
      if (mounted) setState(() => _historyRepairError = null);
      await _completeOnlineTransition();
    } finally {
      _historyRepairDialogOpen = false;
    }
  }

  Future<void> _switchAccount() async {
    _connectionGeneration++;
    _connectionInProgress = false;
    _pendingOnlineRepository = null;
    _rebuildDailyTables = null;
    _rebuildNetWorth = null;
    _reconcileDailyTables = null;
    _refreshFormSnapshot = null;
    _historyRepairError = null;
    await _authService.signOut();
    if (!mounted) return;
    setState(() {
      _account = null;
      _repository = null;
      _startupRepository = null;
      _outboxError = null;
      _state = _GateState.signedOut;
      _error = null;
    });
  }

  bool _isBenignAuthenticationError(Object error) =>
      error is GoogleAuthException &&
      error.message == 'Google sign-in was canceled.';

  void _retry() {
    setState(() {
      _error = null;
      _dataFailure = null;
      _state = _account == null
          ? _GateState.restoringSignIn
          : _GateState.authorizingSheets;
    });
    final account = _account;
    if (account != null) {
      unawaited(_finishSignIn(account));
    } else {
      unawaited(_initialize());
    }
  }
}
