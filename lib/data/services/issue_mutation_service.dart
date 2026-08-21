import 'dart:convert';

import '../../domain/models/issue_mutation_models.dart';
import '../../domain/models/trackstate_models.dart';
import '../providers/trackstate_provider.dart';
import '../repositories/trackstate_repository.dart';

class IssueMutationService {
  IssueMutationService({required TrackStateRepository repository})
    : _repository = repository;

  final TrackStateRepository _repository;

  Future<IssueMutationResult<TrackStateIssue>> createIssue({
    required String summary,
    String description = '',
    String? issueTypeId,
    String? priorityId,
    String? assignee,
    String? reporter,
    String? parentKey,
    String? epicKey,
    Map<String, Object?> fields = const {},
  }) async {
    const operation = 'create';
    final normalizedSummary = summary.trim();
    if (normalizedSummary.isEmpty) {
      return _failure(
        operation: operation,
        issueKey: '',
        category: IssueMutationErrorCategory.validation,
        message: 'Issue summary is required before creating an issue.',
      );
    }

    final providerRepository = _providerRepository;
    if (providerRepository == null) {
      return _unsupported(operation: operation, issueKey: '');
    }

    try {
      return await _performCreateIssue(
        providerRepository,
        summary: normalizedSummary,
        description: description,
        issueTypeId: issueTypeId,
        priorityId: priorityId,
        assignee: assignee,
        reporter: reporter,
        parentKey: parentKey,
        epicKey: epicKey,
        fields: fields,
      );
    } catch (error) {
      return _mapError<TrackStateIssue>(
        operation: operation,
        issueKey: '',
        error: error,
      );
    }
  }

  Future<IssueMutationResult<TrackStateIssue>> _performCreateIssue(
    ProviderBackedTrackStateRepository providerRepository, {
    required String summary,
    required String description,
    String? issueTypeId,
    String? priorityId,
    String? assignee,
    String? reporter,
    String? parentKey,
    String? epicKey,
    required Map<String, Object?> fields,
  }) async {
    const operation = 'create';
    final provider = providerRepository.providerAdapter;
    final permission = await provider.getPermission();
    if (!permission.canWrite) {
      return _failure(
        operation: operation,
        issueKey: '',
        category: IssueMutationErrorCategory.permission,
        message: 'Connect a repository session with write access first.',
      );
    }

    const maxAttempts = 8;
    for (var attempt = 0; attempt < maxAttempts; attempt++) {
      try {
        return await _attemptCreateIssue(
          providerRepository,
          summary: summary,
          description: description,
          issueTypeId: issueTypeId,
          priorityId: priorityId,
          assignee: assignee,
          reporter: reporter,
          parentKey: parentKey,
          epicKey: epicKey,
          fields: fields,
        );
      } catch (error) {
        if (!_isRetriableCreateIndexConflict(error) ||
            attempt == maxAttempts - 1) {
          rethrow;
        }
      }
    }

    return _failure(
      operation: operation,
      issueKey: '',
      category: IssueMutationErrorCategory.conflict,
      message:
          'Could not create an issue because the repository index kept changing.',
    );
  }

  Future<IssueMutationResult<TrackStateIssue>> _attemptCreateIssue(
    ProviderBackedTrackStateRepository providerRepository, {
    required String summary,
    required String description,
    String? issueTypeId,
    String? priorityId,
    String? assignee,
    String? reporter,
    String? parentKey,
    String? epicKey,
    required Map<String, Object?> fields,
  }) async {
    const operation = 'create';
    final provider = providerRepository.providerAdapter;
    await provider.ensureCleanWorktree();
    final snapshot = await providerRepository.loadSnapshot();

    final key = _nextIssueKey(snapshot);
    final projectRoot = snapshot.project.key;
    final writeBranch = await provider.resolveWriteBranch();
    final blobPaths = await _blobPaths(provider, writeBranch);
    final definitions = _resolveCreateDefinitions(
      project: snapshot.project,
      issueTypeId: issueTypeId,
      priorityId: priorityId,
      fields: fields,
    );
    if (definitions.failure != null) {
      return _failure(
        operation: operation,
        issueKey: key,
        category: definitions.failure!.category,
        message: definitions.failure!.message,
      );
    }
    final issueTypeDefinition = definitions.issueType!;
    final priorityDefinition = definitions.priority!;
    final statusDefinition = definitions.status!;

    final hierarchy = _resolveHierarchyForCreate(
      snapshot: snapshot,
      parentKey: parentKey,
      epicKey: epicKey,
      isEpicIssue: issueTypeDefinition.id == 'epic',
    );
    if (hierarchy.failure != null) {
      return _failure(
        operation: operation,
        issueKey: key,
        category: hierarchy.failure!.category,
        message: hierarchy.failure!.message,
        details: hierarchy.failure!.details,
      );
    }
    if (_canonicalConfigId(issueTypeDefinition.id) == 'subtask' &&
        hierarchy.parentKey == null) {
      return _failure(
        operation: operation,
        issueKey: key,
        category: IssueMutationErrorCategory.validation,
        message: 'Sub-task issues require a parent issue.',
      );
    }

    final issueRoot = hierarchy.issueRoot(projectRoot, key);
    final issuePath = '$issueRoot/main.md';
    if (blobPaths.contains(issuePath)) {
      return _failure(
        operation: operation,
        issueKey: key,
        category: IssueMutationErrorCategory.conflict,
        message: 'Issue path $issuePath already exists.',
      );
    }

    final timestamp = DateTime.now().toUtc().toIso8601String();
    final author = _resolveCreateReporter(reporter, providerRepository.session);
    final normalizedAssignee = _normalizeNullableString(assignee) ?? author;
    final coreFields = _CreateIssueFields(
      issueTypeId: issueTypeDefinition.id,
      statusId: statusDefinition.id,
      priorityId: priorityDefinition.id,
      assignee: normalizedAssignee,
      reporter: author,
      parentKey: hierarchy.parentKey,
      epicKey: hierarchy.epicKey,
    );
    final createPayload = _CreateIssuePayload(
      summary: summary,
      description: description.trim(),
      timestamp: timestamp,
      fields: fields,
      core: coreFields,
    );

    final markdown = _buildIssueMarkdown(
      key: key,
      projectKey: snapshot.project.key,
      payload: createPayload,
    );
    final updatedIssues = <_IssueIndexState>[
      for (final issue in snapshot.issues)
        _IssueIndexState.fromIssue(issue),
      _IssueIndexState(
        key: key,
        storagePath: issuePath,
        parentKey: hierarchy.parentKey,
        epicKey: hierarchy.epicKey,
        isArchived: false,
        summary: summary,
        issueTypeId: issueTypeDefinition.id,
        statusId: statusDefinition.id,
        priorityId: priorityDefinition.id,
        assignee: normalizedAssignee,
        labels: _stringListValue(fields['labels']),
        updatedLabel: timestamp,
        links: const [],
      ),
    ];
    final acceptanceCriteria = _normalizeAcceptanceCriteriaContent(
      fields['acceptanceCriteria'],
    );
    final changes = await _createIssueChanges(
      provider: provider,
      writeBranch: writeBranch,
      blobPaths: blobPaths,
      issuePath: issuePath,
      indexPath: '$projectRoot/.trackstate/index/issues.json',
      markdown: markdown,
      updatedIssues: updatedIssues,
      acceptanceCriteria: acceptanceCriteria,
      issueRoot: issueRoot,
    );

    final commitResult = await _applyChanges(
      provider: provider,
      branch: writeBranch,
      message: 'Create $key',
      changes: changes,
    );
    providerRepository.markHostedTreeStale();
    final refreshed = await providerRepository.loadSnapshot();
    final createdIssue = refreshed.issues.firstWhere(
      (candidate) => candidate.key == key,
    );
    return IssueMutationResult.success(
      operation: operation,
      issueKey: key,
      value: createdIssue,
      revision: commitResult.revision,
    );
  }

  String _resolveCreateReporter(String? reporter, ProviderSession? session) =>
      _normalizeNullableString(
        reporter ?? session?.resolvedUserIdentity,
      ) ??
      'unassigned';

  _CreateIssueDefinitions _resolveCreateDefinitions({
    required ProjectConfig project,
    required String? issueTypeId,
    required String? priorityId,
    required Map<String, Object?> fields,
  }) {
    final issueTypeDefinition = _resolveIssueTypeDefinition(
      project,
      issueTypeId,
      fields,
    );
    final priorityDefinition = _resolvePriorityDefinition(
      project,
      priorityId,
      fields,
    );
    final statusDefinition =
        _defaultStatusDefinition(project) ??
        project.statusDefinitions.firstOrNull;
    if (issueTypeDefinition == null ||
        priorityDefinition == null ||
        statusDefinition == null) {
      return _CreateIssueDefinitions.missingDefaults();
    }
    return _CreateIssueDefinitions(
      issueType: issueTypeDefinition,
      priority: priorityDefinition,
      status: statusDefinition,
    );
  }

  TrackStateConfigEntry? _resolveIssueTypeDefinition(
    ProjectConfig project,
    String? issueTypeId,
    Map<String, Object?> fields,
  ) =>
      _resolveConfigEntry(
        issueTypeId ?? fields['issueType']?.toString(),
        project.issueTypeDefinitions,
      ) ??
      _resolveConfigEntry('story', project.issueTypeDefinitions) ??
      project.issueTypeDefinitions.firstOrNull;

  TrackStateConfigEntry? _resolvePriorityDefinition(
    ProjectConfig project,
    String? priorityId,
    Map<String, Object?> fields,
  ) =>
      _resolveConfigEntry(
        priorityId ?? fields['priority']?.toString(),
        project.priorityDefinitions,
      ) ??
      _resolveConfigEntry('medium', project.priorityDefinitions) ??
      project.priorityDefinitions.firstOrNull;

  Future<List<RepositoryFileChange>> _createIssueChanges({
    required TrackStateProviderAdapter provider,
    required String writeBranch,
    required Set<String> blobPaths,
    required String issuePath,
    required String indexPath,
    required String markdown,
    required List<_IssueIndexState> updatedIssues,
    required String? acceptanceCriteria,
    required String issueRoot,
  }) async {
    final changes = <RepositoryFileChange>[
      RepositoryTextFileChange(path: issuePath, content: markdown),
      RepositoryTextFileChange(
        path: indexPath,
        content: '${jsonEncode(_repositoryIndexJson(updatedIssues))}\n',
        expectedRevision: await _existingTextRevision(
          provider,
          path: indexPath,
          ref: writeBranch,
          blobPaths: blobPaths,
        ),
      ),
    ];
    if (acceptanceCriteria != null) {
      changes.add(
        RepositoryTextFileChange(
          path: '$issueRoot/acceptance_criteria.md',
          content: acceptanceCriteria,
        ),
      );
    }
    return changes;
  }

  Future<IssueMutationResult<TrackStateIssue>> updateFields({
    required String issueKey,
    required Map<String, Object?> fields,
  }) async {
    const operation = 'update-fields';
    if (fields.isEmpty) {
      return _failure(
        operation: operation,
        issueKey: issueKey,
        category: IssueMutationErrorCategory.validation,
        message: 'Provide at least one field to update.',
      );
    }
    final prohibitedFields = _prohibitedUpdateFields(fields);
    if (prohibitedFields.isNotEmpty) {
      return _failure(
        operation: operation,
        issueKey: issueKey,
        category: IssueMutationErrorCategory.validation,
        message:
            'Use dedicated lifecycle operations for ${prohibitedFields.join(', ')} changes.',
      );
    }

    final providerRepository = _providerRepository;
    if (providerRepository == null) {
      return _unsupported(operation: operation, issueKey: issueKey);
    }

    try {
      final resolution = await _resolveIssue(
        providerRepository,
        issueKey,
        operation,
      );
      if (resolution.failure != null) {
        return IssueMutationResult.failure(
          operation: operation,
          issueKey: issueKey,
          failure: resolution.failure!,
        );
      }
      final snapshot = resolution.snapshot!;
      final issue = resolution.issue!;
      final provider = providerRepository.providerAdapter;
      final writeBranch = await provider.resolveWriteBranch();
      final blobPaths = await _blobPaths(provider, writeBranch);
      final file = await provider.readTextFile(
        issue.storagePath,
        ref: writeBranch,
      );
      final document = _IssueDocument.parse(file.content);
      final frontmatter = {...document.frontmatter};
      final customFields = {
        ..._mapValue(frontmatter['customFields']),
        ..._extractCustomFields(frontmatter),
      };
      final outcome = _applyFieldEntries(
        fields: fields,
        frontmatter: frontmatter,
        customFields: customFields,
        body: document.body,
        snapshot: snapshot,
        issue: issue,
      );
      if (outcome.failure != null) {
        return _failure(
          operation: operation,
          issueKey: issueKey,
          category: outcome.failure!.category,
          message: outcome.failure!.message,
        );
      }
      frontmatter['customFields'] = customFields.isEmpty ? null : customFields;
      frontmatter['updated'] = DateTime.now().toUtc().toIso8601String();
      final markdown = _writeIssueMarkdown(
        frontmatter: frontmatter,
        body: outcome.body,
      );
      final changes = await _updateFieldChanges(
        provider: provider,
        writeBranch: writeBranch,
        blobPaths: blobPaths,
        snapshot: snapshot,
        issue: issue,
        markdown: markdown,
        fileRevision: file.revision,
        frontmatter: frontmatter,
        body: outcome.body,
        fields: fields,
      );
      final commitResult = await _applyChanges(
        provider: provider,
        branch: writeBranch,
        message: 'Update $issueKey fields',
        changes: changes,
      );
      final refreshed = await providerRepository.hydrateIssue(
        issue,
        scopes: const {IssueHydrationScope.detail},
        force: true,
      );
      return IssueMutationResult.success(
        operation: operation,
        issueKey: issueKey,
        value: refreshed,
        revision: commitResult.revision,
      );
    } catch (error) {
      return _mapError<TrackStateIssue>(
        operation: operation,
        issueKey: issueKey,
        error: error,
      );
    }
  }

  List<String> _prohibitedUpdateFields(Map<String, Object?> fields) => [
    for (final key in fields.keys)
      if (_prohibitedUpdateFieldKeys.contains(key)) key,
  ];

  ({String body, IssueMutationFailure? failure}) _applyFieldEntries({
    required Map<String, Object?> fields,
    required Map<String, Object?> frontmatter,
    required Map<String, Object?> customFields,
    required String body,
    required TrackerSnapshot snapshot,
    required TrackStateIssue issue,
  }) {
    for (final entry in fields.entries) {
      if (entry.key == 'acceptanceCriteria') {
        continue;
      }
      if (_applySimpleUpdateField(entry.key, entry.value, frontmatter)) {
        continue;
      }
      if (_validatedUpdateFieldKeys.contains(entry.key)) {
        final failure = _validatedUpdateFieldFailure(
          entry: entry,
          frontmatter: frontmatter,
          snapshot: snapshot,
          issue: issue,
        );
        if (failure != null) {
          return (body: body, failure: failure);
        }
        body = _updatedBodyAfterField(entry, body);
        continue;
      }
      if (entry.value == null) {
        customFields.remove(entry.key);
      } else {
        customFields[entry.key] = _normalizeStructuredValue(entry.value);
      }
    }
    return (body: body, failure: null);
  }

  bool _applySimpleUpdateField(
    String key,
    Object? value,
    Map<String, Object?> frontmatter,
  ) {
    if (_normalizedStringUpdateFieldKeys.contains(key)) {
      frontmatter[key] = _normalizeNullableString(value);
      return true;
    }
    if (_stringListUpdateFieldKeys.contains(key)) {
      frontmatter[key] = _stringListValue(value);
      return true;
    }
    return false;
  }

  IssueMutationFailure? _validatedUpdateFieldFailure({
    required MapEntry<String, Object?> entry,
    required Map<String, Object?> frontmatter,
    required TrackerSnapshot snapshot,
    required TrackStateIssue issue,
  }) {
    if (entry.key == 'summary') {
      return _summaryUpdateFailure(entry.value, frontmatter);
    }
    if (entry.key == 'priority') {
      return _priorityUpdateFailure(entry.value, snapshot, frontmatter);
    }
    if (entry.key == 'resolution') {
      return _resolutionUpdateFailure(
        entry.value,
        snapshot,
        issue,
        frontmatter,
      );
    }
    return null;
  }

  IssueMutationFailure? _summaryUpdateFailure(
    Object? value,
    Map<String, Object?> frontmatter,
  ) {
    final summary = _normalizeNullableString(value);
    if (summary == null || summary.isEmpty) {
      return const IssueMutationFailure(
        category: IssueMutationErrorCategory.validation,
        message: 'Summary cannot be empty.',
      );
    }
    frontmatter['summary'] = summary;
    return null;
  }

  IssueMutationFailure? _priorityUpdateFailure(
    Object? value,
    TrackerSnapshot snapshot,
    Map<String, Object?> frontmatter,
  ) {
    final priorityDefinition = _resolveConfigEntry(
      value?.toString(),
      snapshot.project.priorityDefinitions,
    );
    if (priorityDefinition == null) {
      return IssueMutationFailure(
        category: IssueMutationErrorCategory.validation,
        message: 'Unknown priority $value.',
      );
    }
    frontmatter['priority'] = priorityDefinition.id;
    return null;
  }

  IssueMutationFailure? _resolutionUpdateFailure(
    Object? value,
    TrackerSnapshot snapshot,
    TrackStateIssue issue,
    Map<String, Object?> frontmatter,
  ) {
    final resolutionDefinition = _resolveResolutionForUpdate(
      snapshot.project,
      issue,
      value,
    );
    if (resolutionDefinition.failure != null) {
      return resolutionDefinition.failure;
    }
    frontmatter['resolution'] = resolutionDefinition.value;
    return null;
  }

  String _updatedBodyAfterField(MapEntry<String, Object?> entry, String body) {
    if (entry.key == 'summary') {
      return _upsertSection(
        body,
        'Summary',
        _normalizeNullableString(entry.value)!,
      );
    }
    if (entry.key == 'description') {
      return _upsertSection(
        body,
        'Description',
        _normalizeNullableString(entry.value) ?? '',
      );
    }
    return body;
  }

  Future<List<RepositoryFileChange>> _updateFieldChanges({
    required TrackStateProviderAdapter provider,
    required String writeBranch,
    required Set<String> blobPaths,
    required TrackerSnapshot snapshot,
    required TrackStateIssue issue,
    required String markdown,
    required String? fileRevision,
    required Map<String, Object?> frontmatter,
    required String body,
    required Map<String, Object?> fields,
  }) async {
    final updatedIndexState = _issueIndexStateFromFrontmatter(
      issue: issue,
      frontmatter: frontmatter,
      body: body,
      project: snapshot.project,
    );
    final indexPath = '${snapshot.project.key}/.trackstate/index/issues.json';
    final changes = <RepositoryFileChange>[
      RepositoryTextFileChange(
        path: issue.storagePath,
        content: markdown,
        expectedRevision: fileRevision,
      ),
      RepositoryTextFileChange(
        path: indexPath,
        content:
            '${jsonEncode(_repositoryIndexJson([for (final candidate in snapshot.issues)
              if (candidate.key == issue.key) updatedIndexState else _IssueIndexState.fromIssue(candidate)]))}\n',
        expectedRevision: await _existingTextRevision(
          provider,
          path: indexPath,
          ref: writeBranch,
          blobPaths: blobPaths,
        ),
      ),
    ];
    if (fields.containsKey('acceptanceCriteria')) {
      changes.add(
        await _acceptanceCriteriaChange(
          provider: provider,
          writeBranch: writeBranch,
          blobPaths: blobPaths,
          acceptancePath:
              '${_issueRoot(issue.storagePath)}/acceptance_criteria.md',
          value: fields['acceptanceCriteria'],
        ),
      );
    }
    return changes;
  }

  Future<RepositoryFileChange> _acceptanceCriteriaChange({
    required TrackStateProviderAdapter provider,
    required String writeBranch,
    required Set<String> blobPaths,
    required String acceptancePath,
    required Object? value,
  }) async {
    final acceptanceCriteria = _normalizeAcceptanceCriteriaContent(value);
    if (acceptanceCriteria == null) {
      return RepositoryDeleteFileChange(
        path: acceptancePath,
        expectedRevision: await _existingTextRevision(
          provider,
          path: acceptancePath,
          ref: writeBranch,
          blobPaths: blobPaths,
        ),
      );
    }
    return RepositoryTextFileChange(
      path: acceptancePath,
      content: acceptanceCriteria,
      expectedRevision: await _existingTextRevision(
        provider,
        path: acceptancePath,
        ref: writeBranch,
        blobPaths: blobPaths,
      ),
    );
  }

  Future<IssueMutationResult<List<TrackStateConfigEntry>>>
  availableTransitions({required String issueKey}) async {
    const operation = 'available-transitions';
    final providerRepository = _providerRepository;
    if (providerRepository == null) {
      return _unsupported(operation: operation, issueKey: issueKey);
    }

    try {
      final resolution = await _resolveIssue(
        providerRepository,
        issueKey,
        operation,
      );
      if (resolution.failure != null) {
        return IssueMutationResult.failure(
          operation: operation,
          issueKey: issueKey,
          failure: resolution.failure!,
        );
      }

      final snapshot = resolution.snapshot!;
      final issue = resolution.issue!;
      final workflow = await _loadWorkflow(
        issue: issue,
        project: snapshot.project,
      );
      final transitions = snapshot.project.statusDefinitions
          .where(
            (status) =>
                _isTransitionAllowed(workflow, issue.statusId, status.id),
          )
          .toList(growable: false);
      return IssueMutationResult.success(
        operation: operation,
        issueKey: issueKey,
        value: transitions,
      );
    } catch (error) {
      return _mapError<List<TrackStateConfigEntry>>(
        operation: operation,
        issueKey: issueKey,
        error: error,
      );
    }
  }

  Future<IssueMutationResult<TrackStateIssue>> transitionIssue({
    required String issueKey,
    required String status,
    String? resolution,
  }) async {
    const operation = 'transition';
    final providerRepository = _providerRepository;
    if (providerRepository == null) {
      return _unsupported(operation: operation, issueKey: issueKey);
    }

    try {
      final resolutionData = await _resolveIssue(
        providerRepository,
        issueKey,
        operation,
      );
      if (resolutionData.failure != null) {
        return IssueMutationResult.failure(
          operation: operation,
          issueKey: issueKey,
          failure: resolutionData.failure!,
        );
      }
      final snapshot = resolutionData.snapshot!;
      final issue = resolutionData.issue!;
      final provider = providerRepository.providerAdapter;
      final writeBranch = await provider.resolveWriteBranch();
      final file = await provider.readTextFile(
        issue.storagePath,
        ref: writeBranch,
      );
      final document = _IssueDocument.parse(file.content);
      final frontmatter = {...document.frontmatter};
      final targetStatus = _resolveConfigEntry(
        status,
        snapshot.project.statusDefinitions,
      );
      if (targetStatus == null) {
        return _failure(
          operation: operation,
          issueKey: issueKey,
          category: IssueMutationErrorCategory.validation,
          message: 'Unknown target status $status.',
        );
      }

      final workflow = await _loadWorkflow(
        issue: issue,
        project: snapshot.project,
      );
      if (!_isTransitionAllowed(workflow, issue.statusId, targetStatus.id)) {
        return _failure(
          operation: operation,
          issueKey: issueKey,
          category: IssueMutationErrorCategory.validation,
          message:
              'Workflow does not allow moving $issueKey from ${issue.statusId} to ${targetStatus.id}.',
        );
      }

      final resolvedResolution = _resolveTransitionResolution(
        issue: issue,
        targetStatusId: targetStatus.id,
        requestedResolutionId: resolution,
        project: snapshot.project,
      );
      if (resolvedResolution.failure != null) {
        return _failure(
          operation: operation,
          issueKey: issueKey,
          category: resolvedResolution.failure!.category,
          message: resolvedResolution.failure!.message,
        );
      }

      frontmatter['status'] = targetStatus.id;
      frontmatter['resolution'] = resolvedResolution.value;
      frontmatter['updated'] = DateTime.now().toUtc().toIso8601String();
      final markdown = _writeIssueMarkdown(
        frontmatter: frontmatter,
        body: document.body,
      );
      final updatedIndexState = _issueIndexStateFromFrontmatter(
        issue: issue,
        frontmatter: frontmatter,
        body: document.body,
        project: snapshot.project,
      );
      final blobPaths = await _blobPaths(provider, writeBranch);
      final indexPath = '${snapshot.project.key}/.trackstate/index/issues.json';
      final writeResult = await _applyChanges(
        provider: provider,
        branch: writeBranch,
        message: 'Move $issueKey to ${targetStatus.name}',
        changes: [
          RepositoryTextFileChange(
            path: issue.storagePath,
            content: markdown,
            expectedRevision: file.revision,
          ),
          RepositoryTextFileChange(
            path: indexPath,
            content:
                '${jsonEncode(_repositoryIndexJson([for (final candidate in snapshot.issues)
                  if (candidate.key == issue.key) updatedIndexState else _IssueIndexState.fromIssue(candidate)]))}\n',
            expectedRevision: await _existingTextRevision(
              provider,
              path: indexPath,
              ref: writeBranch,
              blobPaths: blobPaths,
            ),
          ),
        ],
      );
      final refreshed = await providerRepository.hydrateIssue(
        issue,
        scopes: const {IssueHydrationScope.detail},
        force: true,
      );
      return IssueMutationResult.success(
        operation: operation,
        issueKey: issueKey,
        value: _applyIssueIndexState(refreshed, updatedIndexState),
        revision: writeResult.revision,
      );
    } catch (error) {
      return _mapError<TrackStateIssue>(
        operation: operation,
        issueKey: issueKey,
        error: error,
      );
    }
  }

  Future<IssueMutationResult<TrackStateIssue>> reassignIssue({
    required String issueKey,
    String? parentKey,
    String? epicKey,
  }) async {
    const operation = 'reassign';
    final providerRepository = _providerRepository;
    if (providerRepository == null) {
      return _unsupported(operation: operation, issueKey: issueKey);
    }

    try {
      final resolution = await _resolveIssue(
        providerRepository,
        issueKey,
        operation,
      );
      if (resolution.failure != null) {
        return IssueMutationResult.failure(
          operation: operation,
          issueKey: issueKey,
          failure: resolution.failure!,
        );
      }
      final snapshot = resolution.snapshot!;
      final issue = resolution.issue!;
      final provider = providerRepository.providerAdapter;
      final mutator = switch (provider) {
        final RepositoryFileMutator supported => supported,
        _ => null,
      };
      if (mutator == null) {
        return _unsupported(operation: operation, issueKey: issueKey);
      }

      final hierarchy = _resolveHierarchyForMove(
        snapshot: snapshot,
        issue: issue,
        parentKey: parentKey,
        epicKey: epicKey,
        isEpicIssue: issue.isEpic,
      );
      if (hierarchy.failure != null) {
        return _failure(
          operation: operation,
          issueKey: issueKey,
          category: hierarchy.failure!.category,
          message: hierarchy.failure!.message,
          details: hierarchy.failure!.details,
        );
      }
      if (_isUnchangedHierarchy(issue, hierarchy)) {
        return IssueMutationResult.success(
          operation: operation,
          issueKey: issueKey,
          value: issue,
        );
      }
      return await _performHierarchyMove(
        providerRepository: providerRepository,
        mutator: mutator,
        snapshot: snapshot,
        issue: issue,
        hierarchy: hierarchy,
      );
    } catch (error) {
      return _mapError<TrackStateIssue>(
        operation: operation,
        issueKey: issueKey,
        error: error,
      );
    }
  }

  bool _isUnchangedHierarchy(
    TrackStateIssue issue,
    _HierarchyResolution hierarchy,
  ) =>
      hierarchy.parentKey == issue.parentKey &&
      hierarchy.epicKey == issue.epicKey;

  Future<IssueMutationResult<TrackStateIssue>> _performHierarchyMove({
    required ProviderBackedTrackStateRepository providerRepository,
    required RepositoryFileMutator mutator,
    required TrackerSnapshot snapshot,
    required TrackStateIssue issue,
    required _HierarchyResolution hierarchy,
  }) async {
    const operation = 'reassign';
    final provider = providerRepository.providerAdapter;
    final writeBranch = await provider.resolveWriteBranch();
    final tree = await provider.listTree(ref: writeBranch);
    final blobPaths = tree
        .where((entry) => entry.type == 'blob')
        .map((entry) => entry.path)
        .toSet();
    final oldRoot = _issueRoot(issue.storagePath);
    final newRoot = hierarchy.issueRoot(snapshot.project.key, issue.key);
    final subtreeIssues = _collectSubtreeIssues(snapshot, issue, oldRoot);
    final subtreePaths = _collectSubtreePaths(blobPaths, issue, oldRoot);
    final conflictingPath = _findSubtreeTargetConflict(
      subtreePaths: subtreePaths,
      blobPaths: blobPaths,
      newRoot: newRoot,
      oldRoot: oldRoot,
    );
    if (conflictingPath != null) {
      return _failure(
        operation: operation,
        issueKey: issue.key,
        category: IssueMutationErrorCategory.conflict,
        message: 'Target path $conflictingPath already exists.',
      );
    }

    final movedStateByKey = <String, _IssueIndexState>{};
    final updatedMarkdownByKey = <String, String>{};
    final changes = await _buildSubtreeMoveChanges(
      provider: provider,
      writeBranch: writeBranch,
      blobPaths: blobPaths,
      oldRoot: oldRoot,
      newRoot: newRoot,
      subtreePaths: subtreePaths,
      subtreeIssues: subtreeIssues,
      issueKey: issue.key,
      issue: issue,
      hierarchy: hierarchy,
      movedStateByKey: movedStateByKey,
      updatedMarkdownByKey: updatedMarkdownByKey,
    );

    final indexPath = '${snapshot.project.key}/.trackstate/index/issues.json';
    final updatedIndexStates = [
      for (final candidate in snapshot.issues)
        movedStateByKey[candidate.key] ??
            _IssueIndexState.fromIssue(candidate),
    ];
    changes.add(
      RepositoryTextFileChange(
        path: indexPath,
        content: '${jsonEncode(_repositoryIndexJson(updatedIndexStates))}\n',
        expectedRevision: await _existingTextRevision(
          provider,
          path: indexPath,
          ref: writeBranch,
          blobPaths: blobPaths,
        ),
      ),
    );

    final commitResult = await mutator.applyFileChanges(
      RepositoryFileChangeRequest(
        branch: writeBranch,
        message: 'Move ${issue.key} to canonical hierarchy',
        changes: changes,
      ),
    );
    return _commitHierarchyMove(
      providerRepository: providerRepository,
      provider: provider,
      writeBranch: writeBranch,
      issueKey: issue.key,
      snapshot: snapshot,
      updatedIndexStates: updatedIndexStates,
      movedStateByKey: movedStateByKey,
      updatedMarkdownByKey: updatedMarkdownByKey,
      commitRevision: commitResult.revision,
    );
  }

  List<TrackStateIssue> _collectSubtreeIssues(
    TrackerSnapshot snapshot,
    TrackStateIssue issue,
    String oldRoot,
  ) {
    return snapshot.issues
        .where(
          (candidate) =>
              candidate.storagePath == issue.storagePath ||
              candidate.storagePath.startsWith('$oldRoot/'),
        )
        .toList()
      ..sort((left, right) => left.storagePath.compareTo(right.storagePath));
  }

  List<String> _collectSubtreePaths(
    Set<String> blobPaths,
    TrackStateIssue issue,
    String oldRoot,
  ) {
    return blobPaths
        .where(
          (path) =>
              path == issue.storagePath || path.startsWith('$oldRoot/'),
        )
        .toList()
      ..sort();
  }

  String? _findSubtreeTargetConflict({
    required List<String> subtreePaths,
    required Set<String> blobPaths,
    required String newRoot,
    required String oldRoot,
  }) {
    for (final path in subtreePaths) {
      final newPath = '$newRoot${path.substring(oldRoot.length)}';
      if (blobPaths.contains(newPath) && !subtreePaths.contains(newPath)) {
        return newPath;
      }
    }
    return null;
  }

  Future<List<RepositoryFileChange>> _buildSubtreeMoveChanges({
    required TrackStateProviderAdapter provider,
    required String writeBranch,
    required Set<String> blobPaths,
    required String oldRoot,
    required String newRoot,
    required List<String> subtreePaths,
    required List<TrackStateIssue> subtreeIssues,
    required String issueKey,
    required TrackStateIssue issue,
    required _HierarchyResolution hierarchy,
    required Map<String, _IssueIndexState> movedStateByKey,
    required Map<String, String> updatedMarkdownByKey,
  }) async {
    final changes = <RepositoryFileChange>[];
    for (final path in subtreePaths) {
      final newPath = '$newRoot${path.substring(oldRoot.length)}';
      changes.add(
        await _moveSubtreeFile(
          provider: provider,
          writeBranch: writeBranch,
          blobPaths: blobPaths,
          path: path,
          newPath: newPath,
          issueKey: issueKey,
          issue: issue,
          hierarchy: hierarchy,
          subtreeIssues: subtreeIssues,
          movedStateByKey: movedStateByKey,
          updatedMarkdownByKey: updatedMarkdownByKey,
        ),
      );
      changes.add(
        RepositoryDeleteFileChange(
          path: path,
          expectedRevision: await _existingRevisionForDelete(
            provider,
            path: path,
            ref: writeBranch,
            blobPaths: blobPaths,
          ),
        ),
      );
    }
    return changes;
  }

  Future<RepositoryFileChange> _moveSubtreeFile({
    required TrackStateProviderAdapter provider,
    required String writeBranch,
    required Set<String> blobPaths,
    required String path,
    required String newPath,
    required String issueKey,
    required TrackStateIssue issue,
    required _HierarchyResolution hierarchy,
    required List<TrackStateIssue> subtreeIssues,
    required Map<String, _IssueIndexState> movedStateByKey,
    required Map<String, String> updatedMarkdownByKey,
  }) async {
    if (path.endsWith('/main.md')) {
      return _moveSubtreeIssueFile(
        provider: provider,
        writeBranch: writeBranch,
        blobPaths: blobPaths,
        path: path,
        newPath: newPath,
        issueKey: issueKey,
        issue: issue,
        hierarchy: hierarchy,
        subtreeIssues: subtreeIssues,
        movedStateByKey: movedStateByKey,
        updatedMarkdownByKey: updatedMarkdownByKey,
      );
    }
    if (_isAttachmentMetadataPath(path)) {
      final file = await provider.readTextFile(path, ref: writeBranch);
      return RepositoryTextFileChange(
        path: newPath,
        content: _rebaseAttachmentMetadataContent(
          file.content,
          oldRoot: _issueRoot(path),
          newRoot: _issueRoot(newPath),
        ),
        expectedRevision: await _existingTextRevision(
          provider,
          path: newPath,
          ref: writeBranch,
          blobPaths: blobPaths,
        ),
      );
    }
    if (_isTextArtifactPath(path)) {
      final file = await provider.readTextFile(path, ref: writeBranch);
      return RepositoryTextFileChange(
        path: newPath,
        content: file.content,
        expectedRevision: await _existingTextRevision(
          provider,
          path: newPath,
          ref: writeBranch,
          blobPaths: blobPaths,
        ),
      );
    }
    final attachment = await provider.readAttachment(path, ref: writeBranch);
    return RepositoryBinaryFileChange(
      path: newPath,
      bytes: attachment.bytes,
      expectedRevision: await _existingBinaryRevision(
        provider,
        path: newPath,
        ref: writeBranch,
        blobPaths: blobPaths,
      ),
    );
  }

  Future<RepositoryFileChange> _moveSubtreeIssueFile({
    required TrackStateProviderAdapter provider,
    required String writeBranch,
    required Set<String> blobPaths,
    required String path,
    required String newPath,
    required String issueKey,
    required TrackStateIssue issue,
    required _HierarchyResolution hierarchy,
    required List<TrackStateIssue> subtreeIssues,
    required Map<String, _IssueIndexState> movedStateByKey,
    required Map<String, String> updatedMarkdownByKey,
  }) async {
    final file = await provider.readTextFile(path, ref: writeBranch);
    final document = _IssueDocument.parse(file.content);
    final frontmatter = {...document.frontmatter};
    final currentKey = frontmatter['key']?.toString() ?? '';
    final descendantEpicKey = _rewriteMovedIssueFrontmatter(
      frontmatter,
      currentKey: currentKey,
      issueKey: issueKey,
      issue: issue,
      hierarchy: hierarchy,
    );
    frontmatter['updated'] = DateTime.now().toUtc().toIso8601String();
    final updatedMarkdown = _writeIssueMarkdown(
      frontmatter: frontmatter,
      body: document.body,
    );
    updatedMarkdownByKey[currentKey] = updatedMarkdown;
    final snapshotIssue = subtreeIssues.firstWhere(
      (candidate) => candidate.key == currentKey,
    );
    movedStateByKey[currentKey] = _movedIssueIndexState(
      snapshotIssue: snapshotIssue,
      issueKey: issueKey,
      movedIssueIsEpic: issue.isEpic,
      currentKey: currentKey,
      newPath: newPath,
      hierarchyParentKey: hierarchy.parentKey,
      descendantEpicKey: descendantEpicKey,
      updated: frontmatter['updated'],
    );
    return RepositoryTextFileChange(
      path: newPath,
      content: updatedMarkdown,
      expectedRevision: await _existingTextRevision(
        provider,
        path: newPath,
        ref: writeBranch,
        blobPaths: blobPaths,
      ),
    );
  }

  String? _rewriteMovedIssueFrontmatter(
    Map<String, Object?> frontmatter, {
    required String currentKey,
    required String issueKey,
    required TrackStateIssue issue,
    required _HierarchyResolution hierarchy,
  }) {
    final isMovedIssue = currentKey == issueKey;
    final newEpicForSubtree = issue.isEpic ? issue.key : hierarchy.epicKey;
    final descendantEpicKey = isMovedIssue
        ? hierarchy.epicKey
        : (issue.isEpic ? issue.key : newEpicForSubtree);
    if (isMovedIssue) {
      frontmatter['parent'] = hierarchy.parentKey;
    }
    if (currentKey != issueKey || !issue.isEpic) {
      frontmatter['epic'] = descendantEpicKey;
    } else {
      frontmatter['epic'] = null;
    }
    return descendantEpicKey;
  }

  _IssueIndexState _movedIssueIndexState({
    required TrackStateIssue snapshotIssue,
    required String issueKey,
    required bool movedIssueIsEpic,
    required String currentKey,
    required String newPath,
    required String? hierarchyParentKey,
    required String? descendantEpicKey,
    required Object? updated,
  }) =>
      _IssueIndexState(
        key: currentKey,
        storagePath: newPath,
        parentKey: currentKey == issueKey
            ? hierarchyParentKey
            : snapshotIssue.parentKey,
        epicKey: currentKey == issueKey && movedIssueIsEpic
            ? null
            : descendantEpicKey,
        isArchived: snapshotIssue.isArchived,
        summary: snapshotIssue.summary,
        issueTypeId: snapshotIssue.issueTypeId,
        statusId: snapshotIssue.statusId,
        priorityId: snapshotIssue.priorityId,
        assignee: snapshotIssue.assignee,
        labels: snapshotIssue.labels,
        updatedLabel: updated?.toString() ?? snapshotIssue.updatedLabel,
        links: snapshotIssue.links
            .where((link) => link.direction == 'outward')
            .toList(growable: false),
        resolutionId: snapshotIssue.resolutionId,
      );

  Future<IssueMutationResult<TrackStateIssue>> _commitHierarchyMove({
    required ProviderBackedTrackStateRepository providerRepository,
    required TrackStateProviderAdapter provider,
    required String writeBranch,
    required String issueKey,
    required TrackerSnapshot snapshot,
    required List<_IssueIndexState> updatedIndexStates,
    required Map<String, _IssueIndexState> movedStateByKey,
    required Map<String, String> updatedMarkdownByKey,
    required String? commitRevision,
  }) async {
    const operation = 'reassign';
    final pathByKey = {
      for (final state in updatedIndexStates) state.key: state.storagePath,
    };
    final updatedIssues = [
      for (final candidate in snapshot.issues)
        if (movedStateByKey.containsKey(candidate.key))
          _retargetIssueForHierarchyMove(
            candidate,
            state: movedStateByKey[candidate.key]!,
            pathByKey: pathByKey,
            rawMarkdown: updatedMarkdownByKey[candidate.key],
          )
        else
          candidate,
    ]..sort((left, right) => left.key.compareTo(right.key));
    providerRepository.replaceCachedState(
      snapshot: TrackerSnapshot(
        project: snapshot.project,
        issues: updatedIssues,
        repositoryIndex: _deriveRepositoryIndex(
          updatedIssues,
          snapshot.repositoryIndex.deleted,
        ),
        loadWarnings: snapshot.loadWarnings,
        readiness: snapshot.readiness,
        startupRecovery: snapshot.startupRecovery,
      ),
      tree: await provider.listTree(ref: writeBranch),
    );
    providerRepository.markHostedTreeStale();
    return IssueMutationResult.success(
      operation: operation,
      issueKey: issueKey,
      value: updatedIssues.firstWhere(
        (candidate) => candidate.key == issueKey,
      ),
      revision: commitRevision,
    );
  }

  Future<IssueMutationResult<TrackStateIssue>> addComment({
    required String issueKey,
    required String body,
  }) async {
    const operation = 'comment';
    if (body.trim().isEmpty) {
      return _failure(
        operation: operation,
        issueKey: issueKey,
        category: IssueMutationErrorCategory.validation,
        message: 'Comment body is required before posting.',
      );
    }

    final providerRepository = _providerRepository;
    if (providerRepository == null) {
      return _unsupported(operation: operation, issueKey: issueKey);
    }

    try {
      final resolution = await _resolveIssue(
        providerRepository,
        issueKey,
        operation,
      );
      if (resolution.failure != null) {
        return IssueMutationResult.failure(
          operation: operation,
          issueKey: issueKey,
          failure: resolution.failure!,
        );
      }

      final updatedIssue = await providerRepository.addIssueComment(
        resolution.issue!,
        body,
      );
      final revision = await _currentRepositoryRevision(
        providerRepository.providerAdapter,
      );
      return IssueMutationResult.success(
        operation: operation,
        issueKey: issueKey,
        value: updatedIssue,
        revision: revision,
      );
    } catch (error) {
      return _mapError<TrackStateIssue>(
        operation: operation,
        issueKey: issueKey,
        error: error,
      );
    }
  }

  Future<IssueMutationResult<TrackStateIssue>> createLink({
    required String issueKey,
    required String targetKey,
    required String type,
  }) async {
    const operation = 'link';
    final providerRepository = _providerRepository;
    if (providerRepository == null) {
      return _unsupported(operation: operation, issueKey: issueKey);
    }

    try {
      final resolution = await _resolveIssue(
        providerRepository,
        issueKey,
        operation,
      );
      if (resolution.failure != null) {
        return IssueMutationResult.failure(
          operation: operation,
          issueKey: issueKey,
          failure: resolution.failure!,
        );
      }
      final snapshot = resolution.snapshot!;
      final issue = resolution.issue!;
      final validationFailure = _linkValidationFailure(
        issue: issue,
        issueKey: issueKey,
        targetKey: targetKey,
        type: type,
        snapshot: snapshot,
      );
      if (validationFailure != null) {
        return _failure(
          operation: operation,
          issueKey: issueKey,
          category: validationFailure.category,
          message: validationFailure.message,
          details: validationFailure.details,
        );
      }
      final normalizedLink = _normalizeLinkType(type)!;

      final provider = providerRepository.providerAdapter;
      final writeBranch = await provider.resolveWriteBranch();
      final targetIssue = snapshot.issues.firstWhere(
        (candidate) => candidate.key == targetKey,
      );
      final endpoint = _canonicalLinkEndpoint(
        issue: issue,
        targetIssue: targetIssue,
        targetKey: targetKey,
        normalizedLink: normalizedLink,
      );
      final linksPath = '${endpoint.issueRoot}/links.json';
      final blobPaths = await _blobPaths(provider, writeBranch);
      final existingLinks = _mergedOutwardLinks(
        sourceIssue: endpoint.sourceIssue,
        normalizedLink: normalizedLink,
        canonicalTargetKey: endpoint.targetKey,
      );
      final indexPath = '${snapshot.project.key}/.trackstate/index/issues.json';
      final updatedIndexStates = [
        for (final candidate in snapshot.issues)
          if (candidate.key == endpoint.sourceIssue.key)
            _IssueIndexState.fromIssue(candidate.copyWith(links: existingLinks))
          else
            _IssueIndexState.fromIssue(candidate),
      ];
      final message = 'Link $issueKey to $targetKey';
      final commitResult = await _applyChanges(
        provider: provider,
        branch: writeBranch,
        message: message,
        changes: await _linkChanges(
          provider: provider,
          writeBranch: writeBranch,
          blobPaths: blobPaths,
          linksPath: linksPath,
          indexPath: indexPath,
          snapshot: snapshot,
          updatedIndexStates: updatedIndexStates,
          updatedIssueKey: endpoint.sourceIssue.key,
          existingLinks: existingLinks,
        ),
      );
      providerRepository.markHostedTreeStale();
      final refreshed = await providerRepository.loadSnapshot();
      return IssueMutationResult.success(
        operation: operation,
        issueKey: issueKey,
        value: refreshed.issues.firstWhere(
          (candidate) => candidate.key == issueKey,
        ),
        revision: commitResult.revision,
      );
    } catch (error) {
      return _mapError<TrackStateIssue>(
        operation: operation,
        issueKey: issueKey,
        error: error,
      );
    }
  }

  IssueMutationFailure? _linkValidationFailure({
    required TrackStateIssue issue,
    required String issueKey,
    required String targetKey,
    required String type,
    required TrackerSnapshot snapshot,
  }) {
    if (_normalizedIssueKey(issue.key) == _normalizedIssueKey(targetKey)) {
      return IssueMutationFailure(
        category: IssueMutationErrorCategory.validation,
        message:
            'Issue $issueKey cannot be linked to itself using target key $targetKey.',
        details: <String, Object?>{'targetKey': targetKey},
      );
    }
    final target = snapshot.issues.where(
      (candidate) => candidate.key == targetKey,
    );
    if (target.isEmpty) {
      return IssueMutationFailure(
        category: IssueMutationErrorCategory.notFound,
        message: 'Could not find linked issue $targetKey.',
      );
    }
    if (_normalizeLinkType(type) == null) {
      return IssueMutationFailure(
        category: IssueMutationErrorCategory.validation,
        message: 'Unsupported link type $type.',
      );
    }
    return null;
  }

  ({TrackStateIssue sourceIssue, String targetKey, String issueRoot})
  _canonicalLinkEndpoint({
    required TrackStateIssue issue,
    required TrackStateIssue targetIssue,
    required String targetKey,
    required _NormalizedLink normalizedLink,
  }) {
    final storesCanonicalOutwardLink = normalizedLink.direction == 'inward';
    final sourceIssue = storesCanonicalOutwardLink ? targetIssue : issue;
    return (
      sourceIssue: sourceIssue,
      targetKey: storesCanonicalOutwardLink ? issue.key : targetKey,
      issueRoot: _issueRoot(sourceIssue.storagePath),
    );
  }

  List<IssueLink> _mergedOutwardLinks({
    required TrackStateIssue sourceIssue,
    required _NormalizedLink normalizedLink,
    required String canonicalTargetKey,
  }) {
    final existingLinks = [
      for (final link in sourceIssue.links)
        if (link.direction == 'outward') link,
    ];
    final duplicate = existingLinks.any(
      (entry) =>
          entry.type == normalizedLink.type &&
          entry.targetKey == canonicalTargetKey &&
          entry.direction == 'outward',
    );
    if (!duplicate) {
      existingLinks.add(
        IssueLink(
          type: normalizedLink.type,
          targetKey: canonicalTargetKey,
          direction: 'outward',
        ),
      );
    }
    return existingLinks;
  }

  Future<List<RepositoryFileChange>> _linkChanges({
    required TrackStateProviderAdapter provider,
    required String writeBranch,
    required Set<String> blobPaths,
    required String linksPath,
    required String indexPath,
    required TrackerSnapshot snapshot,
    required List<_IssueIndexState> updatedIndexStates,
    required String updatedIssueKey,
    required List<IssueLink> existingLinks,
  }) async =>
      [
        if (blobPaths.contains(linksPath))
          RepositoryDeleteFileChange(
            path: linksPath,
            expectedRevision: await _existingRevisionForDelete(
              provider,
              path: linksPath,
              ref: writeBranch,
              blobPaths: blobPaths,
            ),
          ),
        RepositoryTextFileChange(
          path: indexPath,
          content: '${jsonEncode(_repositoryIndexJson(updatedIndexStates))}\n',
          expectedRevision: await _existingTextRevision(
            provider,
            path: indexPath,
            ref: writeBranch,
            blobPaths: blobPaths,
          ),
        ),
        RepositoryTextFileChange(
          path: 'links.json',
          content:
              '${jsonEncode(_linksJson(_repositoryRootLinks(snapshot.issues, updatedIssueKey: updatedIssueKey, updatedLinks: existingLinks)))}\n',
          expectedRevision: await _existingTextRevision(
            provider,
            path: 'links.json',
            ref: writeBranch,
            blobPaths: blobPaths,
          ),
        ),
      ];

  Future<IssueMutationResult<TrackStateIssue>> archiveIssue(
    String issueKey,
  ) async {
    const operation = 'archive';
    final providerRepository = _providerRepository;
    if (providerRepository == null) {
      return _unsupported(operation: operation, issueKey: issueKey);
    }

    try {
      final resolution = await _resolveIssue(
        providerRepository,
        issueKey,
        operation,
      );
      if (resolution.failure != null) {
        return IssueMutationResult.failure(
          operation: operation,
          issueKey: issueKey,
          failure: resolution.failure!,
        );
      }
      final archived = await providerRepository.archiveIssue(resolution.issue!);
      return IssueMutationResult.success(
        operation: operation,
        issueKey: issueKey,
        value: archived,
      );
    } catch (error) {
      return _mapError<TrackStateIssue>(
        operation: operation,
        issueKey: issueKey,
        error: error,
      );
    }
  }

  Future<IssueMutationResult<DeletedIssueTombstone>> deleteIssue(
    String issueKey,
  ) async {
    const operation = 'delete';
    final providerRepository = _providerRepository;
    if (providerRepository == null) {
      return _unsupported(operation: operation, issueKey: issueKey);
    }

    try {
      final resolution = await _resolveIssue(
        providerRepository,
        issueKey,
        operation,
      );
      if (resolution.failure != null) {
        return IssueMutationResult.failure(
          operation: operation,
          issueKey: issueKey,
          failure: resolution.failure!,
        );
      }
      final tombstone = await providerRepository.deleteIssue(resolution.issue!);
      return IssueMutationResult.success(
        operation: operation,
        issueKey: issueKey,
        value: tombstone,
      );
    } catch (error) {
      return _mapError<DeletedIssueTombstone>(
        operation: operation,
        issueKey: issueKey,
        error: error,
      );
    }
  }

  ProviderBackedTrackStateRepository? get _providerRepository =>
      switch (_repository) {
        final ProviderBackedTrackStateRepository repository => repository,
        _ => null,
      };

  Future<String?> _currentRepositoryRevision(
    TrackStateProviderAdapter provider,
  ) async {
    final mutator = switch (provider) {
      final RepositoryFileMutator supported => supported,
      _ => null,
    };
    if (mutator == null) {
      return null;
    }
    final branch = await provider.resolveWriteBranch();
    final result = await mutator.applyFileChanges(
      RepositoryFileChangeRequest(
        branch: branch,
        message: 'Read current repository revision',
        changes: const [],
      ),
    );
    return result.revision;
  }

  IssueMutationResult<T> _unsupported<T>({
    required String operation,
    required String issueKey,
  }) => _failure(
    operation: operation,
    issueKey: issueKey,
    category: IssueMutationErrorCategory.providerFailure,
    message: 'This repository implementation does not expose shared mutations.',
  );

  IssueMutationResult<T> _failure<T>({
    required String operation,
    required String issueKey,
    required IssueMutationErrorCategory category,
    required String message,
    Map<String, Object?> details = const {},
  }) => IssueMutationResult.failure(
    operation: operation,
    issueKey: issueKey,
    failure: IssueMutationFailure(
      category: category,
      message: message,
      details: details,
    ),
  );

  Future<_ResolvedIssue> _resolveIssue(
    ProviderBackedTrackStateRepository repository,
    String issueKey,
    String operation,
  ) async {
    final snapshot =
        repository.cachedSnapshot ?? await repository.loadSnapshot();
    final matches = snapshot.issues.where(
      (candidate) => candidate.key == issueKey,
    );
    if (matches.isEmpty) {
      return _ResolvedIssue(
        failure: IssueMutationFailure(
          category: IssueMutationErrorCategory.notFound,
          message: 'Could not find issue $issueKey for $operation.',
        ),
      );
    }
    return _ResolvedIssue(snapshot: snapshot, issue: matches.single);
  }

  IssueMutationResult<T> _mapError<T>({
    required String operation,
    required String issueKey,
    required Object error,
  }) {
    if (error is IssueMutationResult<T>) return error;
    final providerDetails = error is TrackStateProviderException
        ? error.details
        : const <String, Object?>{};
    final normalized = error is TrackStateProviderException
        ? error.message
        : '$error';
    return _failure(
      operation: operation,
      issueKey: issueKey,
      category: _errorCategoryFor(normalized.toLowerCase()),
      message: normalized,
      details: providerDetails,
    );
  }

  IssueMutationErrorCategory _errorCategoryFor(String lower) {
    if (lower.contains('write access')) {
      return IssueMutationErrorCategory.permission;
    }
    if (lower.contains('not find')) {
      return IssueMutationErrorCategory.notFound;
    }
    if (_isDirtyWorktreeMessage(lower)) {
      return IssueMutationErrorCategory.dirtyWorktree;
    }
    if (lower.contains('changed in the current branch') ||
        lower.contains('already exists')) {
      return IssueMutationErrorCategory.conflict;
    }
    if (_isValidationMessage(lower)) {
      return IssueMutationErrorCategory.validation;
    }
    return IssueMutationErrorCategory.providerFailure;
  }

  bool _isDirtyWorktreeMessage(String lower) =>
      lower.contains('staged or unstaged') ||
      (lower.contains('commit') &&
          lower.contains('stash') &&
          lower.contains('clean'));

  bool _isValidationMessage(String lower) =>
      lower.contains('workflow') ||
      lower.contains('unknown') ||
      lower.contains('still has child issues');
}

const _prohibitedUpdateFieldKeys = {
  'status',
  'issueType',
  'parent',
  'epic',
  'archived',
};

const _validatedUpdateFieldKeys = {
  'summary',
  'description',
  'priority',
  'resolution',
};

const _normalizedStringUpdateFieldKeys = {'assignee', 'reporter'};

const _stringListUpdateFieldKeys = {
  'labels',
  'components',
  'fixVersions',
  'watchers',
};

class _CreateIssueDefinitions {
  const _CreateIssueDefinitions({
    this.issueType,
    this.priority,
    this.status,
    this.failure,
  });

  factory _CreateIssueDefinitions.missingDefaults() =>
      const _CreateIssueDefinitions(
        failure: IssueMutationFailure(
          category: IssueMutationErrorCategory.validation,
          message: 'Project configuration is missing required issue defaults.',
        ),
      );

  final TrackStateConfigEntry? issueType;
  final TrackStateConfigEntry? priority;
  final TrackStateConfigEntry? status;
  final IssueMutationFailure? failure;
}

class _ResolvedIssue {
  const _ResolvedIssue({this.snapshot, this.issue, this.failure});

  final TrackerSnapshot? snapshot;
  final TrackStateIssue? issue;
  final IssueMutationFailure? failure;
}

class _HierarchyResolution {
  const _HierarchyResolution({
    this.parentKey,
    this.epicKey,
    this.parentIssue,
    this.epicIssue,
    this.failure,
  });

  final String? parentKey;
  final String? epicKey;
  final TrackStateIssue? parentIssue;
  final TrackStateIssue? epicIssue;
  final IssueMutationFailure? failure;

  String issueRoot(String projectRoot, String issueKey) {
    if (parentIssue != null) {
      return '${_issueRoot(parentIssue!.storagePath)}/$issueKey';
    }
    if (epicIssue != null) {
      return '${_issueRoot(epicIssue!.storagePath)}/$issueKey';
    }
    return '$projectRoot/$issueKey';
  }
}

class _NormalizedLink {
  const _NormalizedLink({required this.type, required this.direction});

  final String type;
  final String direction;
}

class _IssueDocument {
  const _IssueDocument({required this.frontmatter, required this.body});

  factory _IssueDocument.parse(String markdown) {
    final lines = const LineSplitter().convert(markdown);
    if (lines.isEmpty || lines.first.trim() != '---') {
      return _IssueDocument(frontmatter: const {}, body: markdown.trim());
    }
    final endIndex = lines.indexWhere((line) => line.trim() == '---', 1);
    if (endIndex == -1) {
      return _IssueDocument(frontmatter: const {}, body: markdown.trim());
    }
    return _IssueDocument(
      frontmatter: _parseFrontmatter(lines.sublist(1, endIndex)),
      body: lines.skip(endIndex + 1).join('\n').trim(),
    );
  }

  final Map<String, Object?> frontmatter;
  final String body;
}

class _WorkflowDefinition {
  const _WorkflowDefinition({required this.transitions});

  final List<_WorkflowTransition> transitions;
}

class _WorkflowTransition {
  const _WorkflowTransition({required this.fromId, required this.toId});

  final String fromId;
  final String toId;
}

class _IssueIndexState {
  const _IssueIndexState({
    required this.key,
    required this.storagePath,
    required this.parentKey,
    required this.epicKey,
    required this.isArchived,
    required this.summary,
    required this.issueTypeId,
    required this.statusId,
    required this.priorityId,
    required this.assignee,
    required this.labels,
    required this.updatedLabel,
    required this.links,
    this.resolutionId,
  });

  factory _IssueIndexState.fromIssue(TrackStateIssue issue) => _IssueIndexState(
    key: issue.key,
    storagePath: issue.storagePath,
    parentKey: issue.parentKey,
    epicKey: issue.epicKey,
    isArchived: issue.isArchived,
    summary: issue.summary,
    issueTypeId: issue.issueTypeId,
    statusId: issue.statusId,
    priorityId: issue.priorityId,
    assignee: issue.assignee,
    labels: issue.labels,
    updatedLabel: issue.updatedLabel,
    links: issue.links
        .where((link) => link.direction == 'outward')
        .toList(growable: false),
    resolutionId: issue.resolutionId,
  );

  final String key;
  final String storagePath;
  final String? parentKey;
  final String? epicKey;
  final bool isArchived;
  final String summary;
  final String issueTypeId;
  final String priorityId;
  final String statusId;
  final String assignee;
  final List<String> labels;
  final String updatedLabel;
  final List<IssueLink> links;
  final String? resolutionId;
}

TrackStateIssue _retargetIssueForHierarchyMove(
  TrackStateIssue issue, {
  required _IssueIndexState state,
  required Map<String, String> pathByKey,
  String? rawMarkdown,
}) {
  final oldRoot = _issueRoot(issue.storagePath);
  final newRoot = _issueRoot(state.storagePath);

  String rebaseArtifactPath(String path) {
    if (path.isEmpty || !path.startsWith(oldRoot)) {
      return path;
    }
    return '$newRoot${path.substring(oldRoot.length)}';
  }

  return TrackStateIssue(
    key: issue.key,
    project: issue.project,
    issueType: issue.issueType,
    issueTypeId: issue.issueTypeId,
    status: issue.status,
    statusId: issue.statusId,
    priority: issue.priority,
    priorityId: issue.priorityId,
    summary: issue.summary,
    description: issue.description,
    assignee: issue.assignee,
    reporter: issue.reporter,
    labels: issue.labels,
    components: issue.components,
    fixVersionIds: issue.fixVersionIds,
    watchers: issue.watchers,
    customFields: issue.customFields,
    parentKey: state.parentKey,
    epicKey: state.epicKey,
    parentPath: state.parentKey == null ? null : pathByKey[state.parentKey!],
    epicPath: state.epicKey == null ? null : pathByKey[state.epicKey!],
    progress: issue.progress,
    updatedLabel: state.updatedLabel,
    acceptanceCriteria: issue.acceptanceCriteria,
    comments: [
      for (final comment in issue.comments)
        IssueComment(
          id: comment.id,
          author: comment.author,
          body: comment.body,
          updatedLabel: comment.updatedLabel,
          createdAt: comment.createdAt,
          updatedAt: comment.updatedAt,
          storagePath: rebaseArtifactPath(comment.storagePath),
        ),
    ],
    links: issue.links,
    attachments: [
      for (final attachment in issue.attachments)
        attachment.copyWith(
          id: rebaseArtifactPath(attachment.id),
          storagePath: rebaseArtifactPath(attachment.storagePath),
          repositoryPath: attachment.repositoryPath == null
              ? null
              : rebaseArtifactPath(attachment.repositoryPath!),
        ),
    ],
    isArchived: issue.isArchived,
    hasDetailLoaded: issue.hasDetailLoaded,
    hasCommentsLoaded: issue.hasCommentsLoaded,
    hasAttachmentsLoaded: issue.hasAttachmentsLoaded,
    resolutionId: issue.resolutionId,
    storagePath: state.storagePath,
    rawMarkdown: rawMarkdown ?? issue.rawMarkdown,
  );
}

TrackStateIssue _applyIssueIndexState(
  TrackStateIssue issue,
  _IssueIndexState state,
) {
  return TrackStateIssue(
    key: issue.key,
    project: issue.project,
    issueType: issue.issueType,
    issueTypeId: state.issueTypeId,
    status: _issueStatusFromId(state.statusId),
    statusId: state.statusId,
    priority: _issuePriorityFromId(state.priorityId),
    priorityId: state.priorityId,
    summary: state.summary,
    description: issue.description,
    assignee: state.assignee,
    reporter: issue.reporter,
    labels: state.labels,
    components: issue.components,
    fixVersionIds: issue.fixVersionIds,
    watchers: issue.watchers,
    customFields: issue.customFields,
    parentKey: state.parentKey,
    epicKey: state.epicKey,
    parentPath: issue.parentPath,
    epicPath: issue.epicPath,
    progress: issue.progress,
    updatedLabel: state.updatedLabel,
    acceptanceCriteria: issue.acceptanceCriteria,
    comments: issue.comments,
    links: issue.links,
    attachments: issue.attachments,
    isArchived: state.isArchived,
    hasDetailLoaded: issue.hasDetailLoaded,
    hasCommentsLoaded: issue.hasCommentsLoaded,
    hasAttachmentsLoaded: issue.hasAttachmentsLoaded,
    resolutionId: state.resolutionId,
    storagePath: state.storagePath,
    rawMarkdown: issue.rawMarkdown,
  );
}

IssueStatus _issueStatusFromId(String statusId) {
  return switch (_canonicalConfigId(statusId)) {
    'todo' || 'to-do' => IssueStatus.todo,
    'in-progress' => IssueStatus.inProgress,
    'in-review' => IssueStatus.inReview,
    'done' => IssueStatus.done,
    _ => IssueStatus.inProgress,
  };
}

IssuePriority _issuePriorityFromId(String priorityId) {
  return switch (_canonicalConfigId(priorityId)) {
    'highest' => IssuePriority.highest,
    'high' => IssuePriority.high,
    'low' => IssuePriority.low,
    _ => IssuePriority.medium,
  };
}

RepositoryIndex _deriveRepositoryIndex(
  List<TrackStateIssue> issues,
  List<DeletedIssueTombstone> deleted,
) {
  final pathByKey = {for (final issue in issues) issue.key: issue.storagePath};
  final childrenByKey = <String, List<String>>{};
  for (final issue in issues) {
    final relationshipParent = issue.parentKey ?? issue.epicKey;
    if (relationshipParent == null) {
      continue;
    }
    childrenByKey
        .putIfAbsent(relationshipParent, () => <String>[])
        .add(issue.key);
  }
  final entries = [
    for (final issue in issues)
      RepositoryIssueIndexEntry(
        key: issue.key,
        path: issue.storagePath,
        parentKey: issue.parentKey,
        epicKey: issue.epicKey,
        parentPath: issue.parentKey == null
            ? null
            : pathByKey[issue.parentKey!],
        epicPath: issue.epicKey == null ? null : pathByKey[issue.epicKey!],
        childKeys: [...(childrenByKey[issue.key] ?? const <String>[])]..sort(),
        isArchived: issue.isArchived,
        summary: issue.summary,
        issueTypeId: issue.issueTypeId,
        statusId: issue.statusId,
        priorityId: issue.priorityId,
        assignee: _normalizeNullableString(issue.assignee),
        labels: issue.labels,
        updatedLabel: issue.updatedLabel,
        links: issue.links
            .where((link) => link.direction == 'outward')
            .toList(growable: false),
        progress: issue.progress,
        resolutionId: issue.resolutionId,
        revision: null,
      ),
  ]..sort((left, right) => left.key.compareTo(right.key));
  return RepositoryIndex(entries: entries, deleted: deleted);
}

class _CreateIssueFields {
  const _CreateIssueFields({
    required this.issueTypeId,
    required this.statusId,
    required this.priorityId,
    required this.assignee,
    required this.reporter,
    required this.parentKey,
    required this.epicKey,
  });

  final String issueTypeId;
  final String statusId;
  final String priorityId;
  final String assignee;
  final String reporter;
  final String? parentKey;
  final String? epicKey;
}

class _CreateIssuePayload {
  const _CreateIssuePayload({
    required this.summary,
    required this.description,
    required this.timestamp,
    required this.fields,
    required this.core,
  });

  final String summary;
  final String description;
  final String timestamp;
  final Map<String, Object?> fields;
  final _CreateIssueFields core;
}

_HierarchyResolution _resolveHierarchyForCreate({
  required TrackerSnapshot snapshot,
  String? parentKey,
  String? epicKey,
  bool isEpicIssue = false,
}) {
  final normalizedParentKey = _normalizeNullableString(parentKey);
  final normalizedEpicKey = _normalizeNullableString(epicKey);
  if (isEpicIssue &&
      (normalizedParentKey != null || normalizedEpicKey != null)) {
    return const _HierarchyResolution(
      failure: IssueMutationFailure(
        category: IssueMutationErrorCategory.validation,
        message: 'Epic issues cannot belong to a parent issue or another epic.',
      ),
    );
  }
  if (normalizedParentKey != null) {
    return _resolveHierarchyWithParent(
      snapshot: snapshot,
      parentKey: normalizedParentKey,
      epicKey: normalizedEpicKey,
    );
  }
  if (normalizedEpicKey == null) {
    return const _HierarchyResolution();
  }
  return _resolveExplicitEpic(snapshot: snapshot, epicKey: normalizedEpicKey);
}

_HierarchyResolution _resolveHierarchyWithParent({
  required TrackerSnapshot snapshot,
  required String parentKey,
  required String? epicKey,
}) {
  final parent = snapshot.issues.where(
    (candidate) => candidate.key == parentKey,
  );
  if (parent.isEmpty) {
    return const _HierarchyResolution(
      failure: IssueMutationFailure(
        category: IssueMutationErrorCategory.notFound,
        message: 'Could not find parent issue.',
      ),
    );
  }
  final parentIssue = parent.single;
  if (parentIssue.isEpic) {
    return _HierarchyResolution(
      parentKey: null,
      epicKey: parentIssue.key,
      epicIssue: parentIssue,
    );
  }
  final inheritedEpic = parentIssue.epicKey;
  if (epicKey != null && epicKey != inheritedEpic) {
    return const _HierarchyResolution(
      failure: IssueMutationFailure(
        category: IssueMutationErrorCategory.validation,
        message: 'Explicit epic does not match the selected parent hierarchy.',
      ),
    );
  }
  TrackStateIssue? epicIssue;
  if (inheritedEpic != null) {
    final inherited = _resolveInheritedEpic(
      snapshot: snapshot,
      inheritedEpic: inheritedEpic,
    );
    if (inherited.failure != null) {
      return inherited;
    }
    epicIssue = inherited.epicIssue;
  }
  return _HierarchyResolution(
    parentKey: parentIssue.key,
    epicKey: inheritedEpic,
    parentIssue: parentIssue,
    epicIssue: epicIssue,
  );
}

_HierarchyResolution _resolveInheritedEpic({
  required TrackerSnapshot snapshot,
  required String inheritedEpic,
}) {
  final inheritedEpicMatches = snapshot.issues.where(
    (candidate) => candidate.key == inheritedEpic,
  );
  if (inheritedEpicMatches.isEmpty) {
    return const _HierarchyResolution(
      failure: IssueMutationFailure(
        category: IssueMutationErrorCategory.notFound,
        message: 'Could not find epic issue.',
      ),
    );
  }
  final epicIssue = inheritedEpicMatches.single;
  if (!epicIssue.isEpic) {
    return const _HierarchyResolution(
      failure: IssueMutationFailure(
        category: IssueMutationErrorCategory.validation,
        message: 'Explicit epic target must reference an epic issue.',
      ),
    );
  }
  return _HierarchyResolution(epicKey: inheritedEpic, epicIssue: epicIssue);
}

_HierarchyResolution _resolveExplicitEpic({
  required TrackerSnapshot snapshot,
  required String epicKey,
}) {
  final epic = snapshot.issues.where(
    (candidate) => candidate.key == epicKey,
  );
  if (epic.isEmpty) {
    return const _HierarchyResolution(
      failure: IssueMutationFailure(
        category: IssueMutationErrorCategory.notFound,
        message: 'Could not find epic issue.',
      ),
    );
  }
  final epicIssue = epic.single;
  if (!epicIssue.isEpic) {
    return const _HierarchyResolution(
      failure: IssueMutationFailure(
        category: IssueMutationErrorCategory.validation,
        message: 'Explicit epic target must reference an epic issue.',
      ),
    );
  }
  return _HierarchyResolution(epicKey: epicKey, epicIssue: epicIssue);
}
_HierarchyResolution _resolveHierarchyForMove({
  required TrackerSnapshot snapshot,
  required TrackStateIssue issue,
  String? parentKey,
  String? epicKey,
  required bool isEpicIssue,
}) {
  final normalizedParentKey = _normalizeNullableString(parentKey);
  final normalizedEpicKey = _normalizeNullableString(epicKey);
  if (normalizedParentKey == issue.key || normalizedEpicKey == issue.key) {
    return const _HierarchyResolution(
      failure: IssueMutationFailure(
        category: IssueMutationErrorCategory.validation,
        message: 'An issue cannot become its own parent or epic.',
      ),
    );
  }
  if (normalizedParentKey == null) {
    return _resolveHierarchyForCreate(
      snapshot: snapshot,
      parentKey: null,
      epicKey: normalizedEpicKey,
      isEpicIssue: isEpicIssue,
    );
  }
  final parent = snapshot.issues.where(
    (candidate) => candidate.key == normalizedParentKey,
  );
  if (parent.isEmpty) {
    return const _HierarchyResolution(
      failure: IssueMutationFailure(
        category: IssueMutationErrorCategory.notFound,
        message: 'Could not find parent issue.',
      ),
    );
  }
  final parentIssue = parent.single;
  final issueRoot = _issueRoot(issue.storagePath);
  if (parentIssue.storagePath.startsWith('$issueRoot/')) {
    return const _HierarchyResolution(
      failure: IssueMutationFailure(
        category: IssueMutationErrorCategory.validation,
        message: 'Cannot move an issue under one of its descendants.',
      ),
    );
  }
  return _resolveHierarchyForCreate(
    snapshot: snapshot,
    parentKey: normalizedParentKey,
    epicKey: normalizedEpicKey,
    isEpicIssue: isEpicIssue,
  );
}

Future<RepositoryCommitResult> _applyChanges({
  required TrackStateProviderAdapter provider,
  required String branch,
  required String message,
  required List<RepositoryFileChange> changes,
}) async {
  final singleChange = _singleTextChange(changes);
  if (singleChange != null) {
    return _writeSingleTextChange(
      provider: provider,
      branch: branch,
      message: message,
      change: singleChange,
    );
  }
  return _applyMultiFileChanges(
    provider: provider,
    branch: branch,
    message: message,
    changes: changes,
  );
}

RepositoryTextFileChange? _singleTextChange(
  List<RepositoryFileChange> changes,
) {
  final singleChange = changes.length == 1 ? changes.single : null;
  return singleChange is RepositoryTextFileChange ? singleChange : null;
}

Future<RepositoryCommitResult> _writeSingleTextChange({
  required TrackStateProviderAdapter provider,
  required String branch,
  required String message,
  required RepositoryTextFileChange change,
}) async {
  final result = await provider.writeTextFile(
    RepositoryWriteRequest(
      path: change.path,
      content: change.content,
      message: message,
      branch: branch,
      expectedRevision: change.expectedRevision,
    ),
  );
  return RepositoryCommitResult(
    branch: result.branch,
    message: message,
    revision: result.revision,
  );
}

Future<RepositoryCommitResult> _applyMultiFileChanges({
  required TrackStateProviderAdapter provider,
  required String branch,
  required String message,
  required List<RepositoryFileChange> changes,
}) async {
  final mutator = switch (provider) {
    final RepositoryFileMutator supported => supported,
    _ => null,
  };
  if (mutator == null) {
    throw const TrackStateRepositoryException(
      'This repository provider does not support multi-file issue mutations yet.',
    );
  }
  try {
    return await mutator.applyFileChanges(
      RepositoryFileChangeRequest(
        branch: branch,
        message: message,
        changes: changes,
      ),
    );
  } on TrackStateProviderException catch (error) {
    final status = _statusCodeFromProviderException(error);
    // Some fine-grained PATs can write via the Contents API but are rejected
    // by the Git Data API (refs/trees/commits). Fall back to sequential
    // per-file writes so create/update still works for those tokens.
    if (status == 401 || status == 403) {
      return await _applyChangesSequentially(
        provider: provider,
        branch: branch,
        message: message,
        changes: changes,
      );
    }
    rethrow;
  }
}

int? _statusCodeFromProviderException(TrackStateProviderException error) {
  final match = RegExp(r'\((\d{3})\):').firstMatch(error.message);
  if (match == null) return null;
  return int.tryParse(match.group(1) ?? '');
}

Future<RepositoryCommitResult> _applyChangesSequentially({
  required TrackStateProviderAdapter provider,
  required String branch,
  required String message,
  required List<RepositoryFileChange> changes,
}) async {
  RepositoryCommitResult? lastResult;
  for (final change in changes) {
    lastResult = await _applyChangeSequentially(
      provider: provider,
      branch: branch,
      message: message,
      change: change,
    );
  }
  return lastResult ??
      RepositoryCommitResult(branch: branch, message: message, revision: '');
}

Future<RepositoryCommitResult> _applyChangeSequentially({
  required TrackStateProviderAdapter provider,
  required String branch,
  required String message,
  required RepositoryFileChange change,
}) async {
  if (change is RepositoryBinaryFileChange) {
    // Binary changes still require the Git Data API; rethrow so the caller
    // surfaces the original auth error rather than silently dropping data.
    throw const TrackStateRepositoryException(
      'Multi-file binary changes require Git Data API access.',
    );
  }
  if (change is RepositoryDeleteFileChange) {
    // Sequential delete via Contents API is not implemented yet.
    throw const TrackStateRepositoryException(
      'File deletion requires Git Data API access.',
    );
  }
  final textChange = change as RepositoryTextFileChange;
  final result = await provider.writeTextFile(
    RepositoryWriteRequest(
      path: textChange.path,
      content: textChange.content,
      message: message,
      branch: branch,
      expectedRevision: textChange.expectedRevision,
    ),
  );
  return RepositoryCommitResult(
    branch: branch,
    message: message,
    revision: result.revision,
  );
}
Future<Set<String>> _blobPaths(
  TrackStateProviderAdapter provider,
  String ref,
) async => (await provider.listTree(
  ref: ref,
)).where((entry) => entry.type == 'blob').map((entry) => entry.path).toSet();

bool _isTextArtifactPath(String path) {
  final normalized = path.toLowerCase();
  return normalized.endsWith('.md') ||
      normalized.endsWith('.json') ||
      normalized.endsWith('.txt') ||
      normalized.endsWith('.yaml') ||
      normalized.endsWith('.yml');
}

bool _isAttachmentMetadataPath(String path) =>
    path.toLowerCase().endsWith('/attachments.json');

String _rebaseAttachmentMetadataContent(
  String content, {
  required String oldRoot,
  required String newRoot,
}) {
  final json = jsonDecode(content);
  if (json is! List) {
    return content;
  }

  String rebasePathValue(Object? value) {
    final path = value?.toString() ?? '';
    if (path.isEmpty || !path.startsWith(oldRoot)) {
      return path;
    }
    return '$newRoot${path.substring(oldRoot.length)}';
  }

  return '${jsonEncode([
    for (final entry in json)
      if (entry is Map) {for (final mapEntry in entry.entries) mapEntry.key.toString(): switch (mapEntry.key.toString()) {
            'id' || 'storagePath' || 'repositoryPath' => rebasePathValue(mapEntry.value),
            _ => mapEntry.value,
          }} else entry,
  ])}\n';
}

Future<String?> _existingTextRevision(
  TrackStateProviderAdapter provider, {
  required String path,
  required String ref,
  required Set<String> blobPaths,
}) async {
  if (!blobPaths.contains(path)) {
    return null;
  }
  return (await provider.readTextFile(path, ref: ref)).revision;
}

Future<String?> _existingBinaryRevision(
  TrackStateProviderAdapter provider, {
  required String path,
  required String ref,
  required Set<String> blobPaths,
}) async {
  if (!blobPaths.contains(path)) {
    return null;
  }
  return (await provider.readAttachment(path, ref: ref)).revision;
}

Future<String?> _existingRevisionForDelete(
  TrackStateProviderAdapter provider, {
  required String path,
  required String ref,
  required Set<String> blobPaths,
}) async {
  if (!blobPaths.contains(path)) {
    return null;
  }
  if (path.endsWith('.md') || path.endsWith('.json') || path.endsWith('.txt')) {
    return _existingTextRevision(
      provider,
      path: path,
      ref: ref,
      blobPaths: blobPaths,
    );
  }
  return _existingBinaryRevision(
    provider,
    path: path,
    ref: ref,
    blobPaths: blobPaths,
  );
}

bool _isRetriableCreateIndexConflict(Object error) {
  final message = error is TrackStateProviderException
      ? error.message
      : error is TrackStateRepositoryException
      ? error.message
      : '$error';
  final lower = message.toLowerCase();
  return lower.contains('changed in the current branch') &&
      lower.contains('.trackstate/index/issues.json');
}

String _nextIssueKey(TrackerSnapshot snapshot) {
  var highest = 0;
  final pattern = RegExp('^${RegExp.escape(snapshot.project.key)}-(\\d+)\$');
  for (final issue in snapshot.issues) {
    final match = pattern.firstMatch(issue.key);
    final value = int.tryParse(match?.group(1) ?? '');
    if (value != null && value > highest) {
      highest = value;
    }
  }
  for (final tombstone in snapshot.repositoryIndex.deleted) {
    final match = pattern.firstMatch(tombstone.key);
    final value = int.tryParse(match?.group(1) ?? '');
    if (value != null && value > highest) {
      highest = value;
    }
  }
  return '${snapshot.project.key}-${highest + 1}';
}

TrackStateConfigEntry? _resolveConfigEntry(
  String? value,
  List<TrackStateConfigEntry> definitions,
) {
  final normalized = _canonicalConfigId(value);
  if (normalized.isEmpty) {
    return null;
  }
  for (final definition in definitions) {
    if (_canonicalConfigId(definition.id) == normalized ||
        _canonicalConfigId(definition.name) == normalized ||
        definition.localizedLabels.values.any(
          (label) => _canonicalConfigId(label) == normalized,
        )) {
      return definition;
    }
  }
  return null;
}

TrackStateConfigEntry? _defaultStatusDefinition(ProjectConfig project) =>
    _resolveConfigEntry('todo', project.statusDefinitions) ??
    project.statusDefinitions.firstOrNull;

IssueMutationResult<String?> _resolveResolutionForUpdate(
  ProjectConfig project,
  TrackStateIssue issue,
  Object? value,
) {
  if (_isEmptyResolutionValue(value)) {
    return const IssueMutationResult.success(
      operation: 'resolution',
      issueKey: '',
      value: null,
    );
  }
  return _resolveRequiredResolution(project, issue, value);
}

bool _isEmptyResolutionValue(Object? value) =>
    value == null || value.toString().trim().isEmpty;

IssueMutationResult<String?> _resolveRequiredResolution(
  ProjectConfig project,
  TrackStateIssue issue,
  Object? value,
) {
  if (issue.status != IssueStatus.done) {
    return const IssueMutationResult.failure(
      operation: 'resolution',
      issueKey: '',
      failure: IssueMutationFailure(
        category: IssueMutationErrorCategory.validation,
        message: 'Only done issues can keep a resolution.',
      ),
    );
  }
  final definition = _resolveConfigEntry(
    value.toString(),
    project.resolutionDefinitions,
  );
  if (definition == null) {
    return IssueMutationResult.failure(
      operation: 'resolution',
      issueKey: '',
      failure: IssueMutationFailure(
        category: IssueMutationErrorCategory.validation,
        message: 'Unknown resolution $value.',
      ),
    );
  }
  return IssueMutationResult.success(
    operation: 'resolution',
    issueKey: '',
    value: definition.id,
  );
}
IssueMutationResult<String?> _resolveTransitionResolution({
  required TrackStateIssue issue,
  required String targetStatusId,
  required String? requestedResolutionId,
  required ProjectConfig project,
}) {
  final targetStatusIsDone = _canonicalConfigId(targetStatusId) == 'done';
  if (!targetStatusIsDone) {
    return const IssueMutationResult.success(
      operation: 'resolution',
      issueKey: '',
      value: null,
    );
  }
  final resolved = _normalizeNullableString(requestedResolutionId);
  if (resolved != null) {
    final definition = _resolveConfigEntry(
      resolved,
      project.resolutionDefinitions,
    );
    if (definition == null) {
      return IssueMutationResult.failure(
        operation: 'resolution',
        issueKey: issue.key,
        failure: IssueMutationFailure(
          category: IssueMutationErrorCategory.validation,
          message: 'Unknown resolution $requestedResolutionId.',
        ),
      );
    }
    return IssueMutationResult.success(
      operation: 'resolution',
      issueKey: issue.key,
      value: definition.id,
    );
  }
  final resolutionDefinitions = project.resolutionDefinitions;
  if (resolutionDefinitions.length == 1) {
    return IssueMutationResult.success(
      operation: 'resolution',
      issueKey: issue.key,
      value: resolutionDefinitions.single.id,
    );
  }
  return IssueMutationResult.failure(
    operation: 'resolution',
    issueKey: issue.key,
    failure: const IssueMutationFailure(
      category: IssueMutationErrorCategory.validation,
      message: 'Done transitions must include a resolution.',
    ),
  );
}

Future<_WorkflowDefinition> _loadWorkflow({
  required TrackStateIssue issue,
  required ProjectConfig project,
}) async {
  if (project.workflowDefinitions.isEmpty) {
    // No config/workflows.json means no transition restrictions; use a
    // permissive default so the repository works out of the box.
    return _permissiveWorkflow(project.statusDefinitions);
  }
  final issueTypeDefinition = project.issueTypeDefinitions.where(
    (definition) => definition.id == issue.issueTypeId,
  );
  final workflowId = issueTypeDefinition.isNotEmpty
      ? issueTypeDefinition.first.workflowId
      : null;
  final selectedWorkflow = project.workflowDefinitions
      .where(
        (workflow) =>
            workflow.id == workflowId ||
            (workflowId == null && workflow.id == 'default'),
      )
      .toList();
  final workflow = selectedWorkflow.isNotEmpty
      ? selectedWorkflow.first
      : project.workflowDefinitions.first;
  return _WorkflowDefinition(
    transitions: [
      for (final transition in workflow.transitions)
        _WorkflowTransition(
          fromId: transition.fromStatusId,
          toId: transition.toStatusId,
        ),
    ],
  );
}

_WorkflowDefinition _permissiveWorkflow(
  List<TrackStateConfigEntry> statusDefinitions,
) {
  final statusIds = statusDefinitions.map((status) => status.id).toList();
  return _WorkflowDefinition(
    transitions: [
      for (final fromId in statusIds)
        for (final toId in statusIds)
          if (fromId != toId)
            _WorkflowTransition(fromId: fromId, toId: toId),
    ],
  );
}

bool _isTransitionAllowed(
  _WorkflowDefinition workflow,
  String currentStatusId,
  String targetStatusId,
) {
  final normalizedCurrent = _canonicalConfigId(currentStatusId);
  final normalizedTarget = _canonicalConfigId(targetStatusId);
  return workflow.transitions.any(
    (transition) =>
        _canonicalConfigId(transition.fromId) == normalizedCurrent &&
        _canonicalConfigId(transition.toId) == normalizedTarget,
  );
}

_NormalizedLink? _normalizeLinkType(String value) {
  final normalized = _canonicalConfigId(value);
  return switch (normalized) {
    'blocks' => const _NormalizedLink(type: 'blocks', direction: 'outward'),
    'is-blocked-by' => const _NormalizedLink(
      type: 'blocks',
      direction: 'inward',
    ),
    'relates' || 'relates-to' => const _NormalizedLink(
      type: 'relates-to',
      direction: 'outward',
    ),
    'duplicates' => const _NormalizedLink(
      type: 'duplicates',
      direction: 'outward',
    ),
    'is-duplicated-by' => const _NormalizedLink(
      type: 'duplicates',
      direction: 'inward',
    ),
    'clones' => const _NormalizedLink(type: 'clones', direction: 'outward'),
    'is-cloned-by' => const _NormalizedLink(
      type: 'clones',
      direction: 'inward',
    ),
    _ => null,
  };
}

List<Map<String, Object?>> _linksJson(List<IssueLink> links) => [
  for (final link in links)
    {'type': link.type, 'target': link.targetKey, 'direction': link.direction},
];

List<IssueLink> _repositoryRootLinks(
  List<TrackStateIssue> issues, {
  required String updatedIssueKey,
  required List<IssueLink> updatedLinks,
}) {
  final aggregateLinks = <IssueLink>[];
  final sortedIssues = [...issues]
    ..sort((left, right) => left.key.compareTo(right.key));
  for (final issue in sortedIssues) {
    if (issue.key == updatedIssueKey) {
      aggregateLinks.addAll(updatedLinks);
      continue;
    }
    aggregateLinks.addAll(
      issue.links.where((link) => link.direction == 'outward'),
    );
  }
  return aggregateLinks;
}

Map<String, Object?> _parseFrontmatter(List<String> lines) {
  final result = <String, Object?>{};
  final state = _FrontmatterParseState();

  for (final rawLine in lines) {
    if (rawLine.trim().isEmpty) {
      continue;
    }
    final indent = rawLine.length - rawLine.trimLeft().length;
    final trimmed = rawLine.trimRight().trimLeft();
    final listItem = RegExp(r'^-\s+(.+)$').firstMatch(trimmed);
    final keyValue = RegExp(r'^([A-Za-z0-9_-]+):\s*(.*)$').firstMatch(trimmed);

    if (indent == 0) {
      _applyRootFrontmatterLine(state, result, keyValue);
      continue;
    }
    if (indent == 2) {
      _applyChildFrontmatterLine(state, result, listItem, keyValue);
      continue;
    }
    if (indent == 4) {
      _applyMapListFrontmatterLine(state, result, listItem);
    }
  }

  return result;
}

class _FrontmatterParseState {
  String? pendingRootKey;
  String? activeRootListKey;
  String? activeMapKey;
  String? pendingMapListKey;
}

void _applyRootFrontmatterLine(
  _FrontmatterParseState state,
  Map<String, Object?> result,
  RegExpMatch? keyValue,
) {
  state.pendingRootKey = null;
  state.activeRootListKey = null;
  state.activeMapKey = null;
  state.pendingMapListKey = null;
  if (keyValue == null) return;
  final key = keyValue.group(1)!;
  final rawValue = keyValue.group(2)!.trim();
  if (rawValue.isEmpty) {
    state.pendingRootKey = key;
    result[key] = null;
  } else {
    result[key] = _parseScalar(rawValue);
  }
}

void _applyChildFrontmatterLine(
  _FrontmatterParseState state,
  Map<String, Object?> result,
  RegExpMatch? listItem,
  RegExpMatch? keyValue,
) {
  if (state.pendingRootKey != null &&
      _beginNestedRootValue(state, result, listItem, keyValue)) {
    return;
  }
  _appendActiveFrontmatterValue(state, result, listItem, keyValue);
}

bool _beginNestedRootValue(
  _FrontmatterParseState state,
  Map<String, Object?> result,
  RegExpMatch? listItem,
  RegExpMatch? keyValue,
) {
  final rootKey = state.pendingRootKey!;
  if (listItem != null) {
    final list = <Object?>[];
    result[rootKey] = list;
    state.activeRootListKey = rootKey;
    state.pendingRootKey = null;
    list.add(_parseScalar(listItem.group(1)!));
    return true;
  }
  if (keyValue != null) {
    final map = <String, Object?>{};
    result[rootKey] = map;
    state.activeMapKey = rootKey;
    state.pendingRootKey = null;
    _setNestedMapEntry(state, map, keyValue);
    return true;
  }
  return false;
}

void _appendActiveFrontmatterValue(
  _FrontmatterParseState state,
  Map<String, Object?> result,
  RegExpMatch? listItem,
  RegExpMatch? keyValue,
) {
  if (_appendsActiveRootListValue(state, listItem)) {
    (result[state.activeRootListKey] as List<Object?>).add(
      _parseScalar(listItem!.group(1)!),
    );
    return;
  }
  if (_appendsActiveMapEntry(state, keyValue)) {
    _setNestedMapEntry(
      state,
      result[state.activeMapKey] as Map<String, Object?>,
      keyValue!,
    );
  }
}

bool _appendsActiveRootListValue(
  _FrontmatterParseState state,
  RegExpMatch? listItem,
) => state.activeRootListKey != null && listItem != null;

bool _appendsActiveMapEntry(
  _FrontmatterParseState state,
  RegExpMatch? keyValue,
) => state.activeMapKey != null && keyValue != null;

void _setNestedMapEntry(
  _FrontmatterParseState state,
  Map<String, Object?> map,
  RegExpMatch keyValue,
) {
  final nestedKey = keyValue.group(1)!;
  final nestedValue = keyValue.group(2)!.trim();
  if (nestedValue.isEmpty) {
    state.pendingMapListKey = nestedKey;
    map[nestedKey] = null;
  } else {
    state.pendingMapListKey = null;
    map[nestedKey] = _parseScalar(nestedValue);
  }
}

void _applyMapListFrontmatterLine(
  _FrontmatterParseState state,
  Map<String, Object?> result,
  RegExpMatch? listItem,
) {
  final mapKey = state.activeMapKey;
  final mapListKey = state.pendingMapListKey;
  if (!_isActiveMapListLine(mapKey, mapListKey, listItem)) {
    return;
  }
  final map = result[mapKey!] as Map<String, Object?>;
  final list = (map[mapListKey!] as List<Object?>?) ?? <Object?>[];
  map[mapListKey] = list;
  list.add(_parseScalar(listItem!.group(1)!));
}

bool _isActiveMapListLine(
  String? mapKey,
  String? mapListKey,
  RegExpMatch? listItem,
) => mapKey != null && mapListKey != null && listItem != null;
Object? _parseScalar(String value) {
  final trimmed = value.trim();
  if (trimmed == 'null') return null;
  if (trimmed == 'true') return true;
  if (trimmed == 'false') return false;
  final structured = _tryParseStructuredValue(trimmed);
  if (structured.$1) return structured.$2;
  final unquoted = _tryUnquoteScalar(trimmed);
  if (unquoted.$1) return unquoted.$2;
  final intValue = int.tryParse(trimmed);
  if (intValue != null) return intValue;
  final doubleValue = double.tryParse(trimmed);
  if (doubleValue != null) return doubleValue;
  return trimmed;
}

(bool, Object?) _tryParseStructuredValue(String trimmed) {
  final looksStructured =
      (trimmed.startsWith('{') && trimmed.endsWith('}')) ||
      (trimmed.startsWith('[') && trimmed.endsWith(']'));
  if (!looksStructured) return (false, null);
  try {
    return (true, _normalizeStructuredValue(jsonDecode(trimmed)));
  } on FormatException {
    return (true, trimmed);
  }
}

(bool, Object?) _tryUnquoteScalar(String trimmed) {
  final isQuoted =
      (trimmed.startsWith('"') && trimmed.endsWith('"')) ||
      (trimmed.startsWith("'") && trimmed.endsWith("'"));
  if (!isQuoted) return (false, null);
  return (true, trimmed.substring(1, trimmed.length - 1));
}
String _buildIssueMarkdown({
  required String key,
  required String projectKey,
  required _CreateIssuePayload payload,
}) {
  final frontmatter = <String, Object?>{
    'key': key,
    'project': projectKey,
    'issueType': payload.core.issueTypeId,
    'status': payload.core.statusId,
    'priority': payload.core.priorityId,
    'summary': payload.summary,
    'assignee': payload.core.assignee,
    'reporter': payload.core.reporter,
    'labels': _stringListValue(payload.fields['labels']),
    'components': _stringListValue(payload.fields['components']),
    'fixVersions': _stringListValue(payload.fields['fixVersions']),
    'watchers': _stringListValue(payload.fields['watchers']),
    'parent': payload.core.parentKey,
    'epic': payload.core.epicKey,
    'created': payload.timestamp,
    'updated': payload.timestamp,
  };
  final customFields = {
    for (final entry in payload.fields.entries)
      if (!_reservedCreateFieldKeys.contains(entry.key) && entry.value != null)
        entry.key: _normalizeStructuredValue(entry.value),
  };
  if (customFields.isNotEmpty) {
    frontmatter['customFields'] = customFields;
  }
  final body = _upsertSection(
    _upsertSection('', 'Summary', payload.summary),
    'Description',
    payload.description,
  );
  return _writeIssueMarkdown(frontmatter: frontmatter, body: body);
}

const _reservedCreateFieldKeys = {
  'summary',
  'description',
  'issueType',
  'status',
  'priority',
  'assignee',
  'reporter',
  'labels',
  'components',
  'fixVersions',
  'watchers',
  'parent',
  'epic',
  'acceptanceCriteria',
};

String _writeIssueMarkdown({
  required Map<String, Object?> frontmatter,
  required String body,
}) {
  final orderedKeys = <String>[
    'key',
    'project',
    'issueType',
    'status',
    'priority',
    'summary',
    'assignee',
    'reporter',
    'labels',
    'components',
    'fixVersions',
    'watchers',
    'customFields',
    'parent',
    'epic',
    'created',
    'updated',
    'archived',
    'resolution',
    ...(() {
      final extraKeys =
          frontmatter.keys
              .where((key) => !_defaultFrontmatterOrder.contains(key))
              .toList()
            ..sort();
      return extraKeys;
    })(),
  ];
  final buffer = StringBuffer()..writeln('---');
  for (final key in orderedKeys) {
    if (!frontmatter.containsKey(key)) continue;
    _writeFrontmatterEntry(buffer, key, frontmatter[key]);
  }
  buffer
    ..writeln('---')
    ..writeln();
  final normalizedBody = body.trim();
  if (normalizedBody.isNotEmpty) {
    buffer.writeln(normalizedBody);
  }
  return '${buffer.toString().trimRight()}\n';
}

const _defaultFrontmatterOrder = {
  'key',
  'project',
  'issueType',
  'status',
  'priority',
  'summary',
  'assignee',
  'reporter',
  'labels',
  'components',
  'fixVersions',
  'watchers',
  'customFields',
  'parent',
  'epic',
  'created',
  'updated',
  'archived',
  'resolution',
};

void _writeFrontmatterEntry(StringBuffer buffer, String key, Object? value) {
  if (value == null) {
    buffer.writeln('$key: null');
    return;
  }
  if (value is bool || value is num) {
    buffer.writeln('$key: $value');
    return;
  }
  if (value is List || value is Map) {
    buffer.writeln('$key: ${jsonEncode(_normalizeStructuredValue(value))}');
    return;
  }
  final text = value.toString();
  if (RegExp(r'^[A-Za-z0-9._/\-]+$').hasMatch(text)) {
    buffer.writeln('$key: $text');
    return;
  }
  final escaped = text.replaceAll('\\', '\\\\').replaceAll('"', '\\"');
  buffer.writeln('$key: "$escaped"');
}

String _upsertSection(String markdown, String title, String content) {
  final normalizedContent = content.trim().isEmpty && title == 'Description'
      ? 'Describe the issue.'
      : content.trim();
  final header = '# $title';
  final start = markdown.indexOf(header);
  if (start != -1) {
    final nextHeaderStart = markdown.indexOf('\n# ', start + header.length);
    final prefix = markdown.substring(0, start);
    final replacement = '$header\n\n$normalizedContent';
    if (nextHeaderStart == -1) {
      return '$prefix$replacement';
    }
    final suffix = markdown.substring(nextHeaderStart + 1);
    return '$prefix$replacement\n\n$suffix';
  }
  final trimmed = markdown.trimRight();
  final separator = trimmed.isEmpty ? '' : '\n\n';
  return '$trimmed$separator# $title\n\n$normalizedContent';
}

String _issueRoot(String storagePath) =>
    storagePath.substring(0, storagePath.lastIndexOf('/'));

String _normalizedIssueKey(String key) => key.trim().toUpperCase();

bool? _boolValue(Object? value) {
  if (value is bool) {
    return value;
  }
  final text = value?.toString().trim().toLowerCase();
  return switch (text) {
    'true' => true,
    'false' => false,
    _ => null,
  };
}

String? _normalizeNullableString(Object? value) {
  final text = value?.toString().trim();
  if (text == null || text.isEmpty || text == 'null') {
    return null;
  }
  return text;
}

String? _readSection(String body, String title) {
  final pattern = RegExp(
    '^#\\s+$title\\s*\$([\\s\\S]*?)(?=^#\\s+|\\z)',
    multiLine: true,
    caseSensitive: false,
  );
  final match = pattern.firstMatch(body);
  return match?.group(1)?.trim();
}

String _canonicalConfigId(String? value) {
  final normalized = (value ?? '').trim().toLowerCase();
  if (normalized.isEmpty) {
    return '';
  }
  return normalized
      .replaceAll('&', 'and')
      .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
      .replaceAll(RegExp(r'-+'), '-')
      .replaceAll(RegExp(r'^-|-$'), '');
}

List<String> _stringListValue(Object? value) {
  if (value is List) {
    return value
        .map((entry) => entry.toString().trim())
        .where((entry) => entry.isNotEmpty)
        .toList(growable: false);
  }
  final text = _normalizeNullableString(value);
  if (text == null) {
    return const [];
  }
  return text
      .split(',')
      .map((entry) => entry.trim())
      .where((entry) => entry.isNotEmpty)
      .toList(growable: false);
}

Map<String, Object?> _mapValue(Object? value) {
  if (value is! Map) {
    return <String, Object?>{};
  }
  return {
    for (final entry in value.entries)
      entry.key.toString(): _normalizeStructuredValue(entry.value),
  };
}

Map<String, Object?> _extractCustomFields(Map<String, Object?> frontmatter) {
  final result = <String, Object?>{};
  for (final entry in frontmatter.entries) {
    if (_defaultFrontmatterOrder.contains(entry.key)) {
      continue;
    }
    result[entry.key] = _normalizeStructuredValue(entry.value);
  }
  return result;
}

Object? _normalizeStructuredValue(Object? value) {
  if (value is List) {
    return value
        .map<Object?>((entry) => _normalizeStructuredValue(entry))
        .toList(growable: false);
  }
  if (value is Map) {
    return {
      for (final entry in value.entries)
        entry.key.toString(): _normalizeStructuredValue(entry.value),
    };
  }
  return value;
}

String? _normalizeAcceptanceCriteriaContent(Object? value) {
  if (value == null) {
    return null;
  }
  final lines = switch (value) {
    final List entries =>
      entries
          .map((entry) => entry.toString().trim())
          .where((entry) => entry.isNotEmpty)
          .toList(growable: false),
    _ =>
      const LineSplitter()
          .convert(value.toString())
          .map((line) {
            final trimmed = line.trim();
            if (trimmed.startsWith('- ')) {
              return trimmed.substring(2).trim();
            }
            return trimmed;
          })
          .where((line) => line.isNotEmpty)
          .toList(growable: false),
  };
  if (lines.isEmpty) {
    return null;
  }
  return '${lines.map((line) => '- $line').join('\n')}\n';
}

_IssueIndexState _issueIndexStateFromFrontmatter({
  required TrackStateIssue issue,
  required Map<String, Object?> frontmatter,
  required String body,
  required ProjectConfig project,
}) {
  final issueTypeId =
      _resolveConfigEntry(
        frontmatter['issueType']?.toString(),
        project.issueTypeDefinitions,
      )?.id ??
      issue.issueTypeId;
  final statusId =
      _resolveConfigEntry(
        frontmatter['status']?.toString(),
        project.statusDefinitions,
      )?.id ??
      issue.statusId;
  final priorityId =
      _resolveConfigEntry(
        frontmatter['priority']?.toString(),
        project.priorityDefinitions,
      )?.id ??
      issue.priorityId;
  final resolutionId =
      _resolveConfigEntry(
        frontmatter['resolution']?.toString(),
        project.resolutionDefinitions,
      )?.id ??
      _normalizeNullableString(frontmatter['resolution']) ??
      issue.resolutionId;
  final summary =
      _normalizeNullableString(frontmatter['summary']) ??
      _readSection(body, 'Summary') ??
      issue.summary;
  return _IssueIndexState(
    key: issue.key,
    storagePath: issue.storagePath,
    parentKey: issue.parentKey,
    epicKey: issue.epicKey,
    isArchived: _boolValue(frontmatter['archived']) ?? issue.isArchived,
    summary: summary,
    issueTypeId: issueTypeId,
    statusId: statusId,
    priorityId: priorityId,
    assignee:
        _normalizeNullableString(frontmatter['assignee']) ?? issue.assignee,
    labels: _stringListValue(frontmatter['labels']),
    updatedLabel: frontmatter['updated']?.toString() ?? issue.updatedLabel,
    links: issue.links
        .where((link) => link.direction == 'outward')
        .toList(growable: false),
    resolutionId: resolutionId,
  );
}

List<Map<String, Object?>> _repositoryIndexJson(List<_IssueIndexState> issues) {
  final pathByKey = {for (final issue in issues) issue.key: issue.storagePath};
  final childrenByKey = <String, List<String>>{};
  for (final issue in issues) {
    final relationshipParent = issue.parentKey ?? issue.epicKey;
    if (relationshipParent == null) {
      continue;
    }
    childrenByKey
        .putIfAbsent(relationshipParent, () => <String>[])
        .add(issue.key);
  }
  return [
    for (final issue in [
      ...issues,
    ]..sort((left, right) => left.key.compareTo(right.key)))
      {
        'key': issue.key,
        'path': issue.storagePath,
        'parent': issue.parentKey,
        'epic': issue.epicKey,
        'parentPath': issue.parentKey == null
            ? null
            : pathByKey[issue.parentKey!],
        'epicPath': issue.epicKey == null ? null : pathByKey[issue.epicKey!],
        'summary': issue.summary,
        'issueType': issue.issueTypeId,
        'status': issue.statusId,
        'priority': issue.priorityId,
        'assignee': issue.assignee,
        'labels': issue.labels,
        'updated': issue.updatedLabel,
        if (issue.links.isNotEmpty) 'links': _linksJson(issue.links),
        'resolution': issue.resolutionId,
        'children': [...(childrenByKey[issue.key] ?? const <String>[])]..sort(),
        'archived': issue.isArchived,
      },
  ];
}
