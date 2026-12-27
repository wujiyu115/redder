import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:reeder/l10n/app_localizations.dart';

import '../../core/constants/app_dimensions.dart';
import '../../core/database/app_database.dart' show Filter, Tag;
import '../../core/theme/app_theme.dart';
import '../../data/models/feed.dart';
import '../../data/models/feed_item.dart';
import '../../data/models/filter_helpers.dart';
import '../../data/models/search_options.dart';
import '../../data/services/filter_action_service.dart'
    show FilterActionPreview;
import '../../shared/providers/account_provider.dart';
import '../../shared/widgets/reeder_list_tile.dart';
import '../search/search_options_dialog.dart';
import '../source_list/source_list_controller.dart';
import '../../shared/widgets/reeder_scaffold.dart';
import '../../shared/widgets/reeder_nav_bar.dart';
import '../../shared/widgets/reeder_text_field.dart';
import '../../shared/widgets/reeder_switch.dart';
import '../../shared/widgets/reeder_section_header.dart';
import '../../shared/widgets/reeder_button.dart';
import '../../shared/widgets/reeder_dialog.dart';
import '../../shared/widgets/shimmer_loading.dart';
import 'filter_action_providers.dart';
import 'filter_action_strings.dart';
import 'filter_controller.dart';
import 'filter_editor_strings.dart';

/// Page for creating or editing a content filter.
///
/// Allows configuring:
/// - Filter name
/// - Include keywords (items must contain at least one)
/// - Exclude keywords (items containing any are filtered out)
/// - Media type filter (article/audio/video/image)
/// - Feed type filter (blog/podcast/video/mixed)
/// - Whole word matching toggle
class FilterEditorPage extends ConsumerStatefulWidget {
  /// The filter ID to edit. Null for creating a new filter.
  final int? filterId;
  final SavedSearch? search;

  const FilterEditorPage({
    super.key,
    this.filterId,
    this.search,
  });

  @override
  ConsumerState<FilterEditorPage> createState() => _FilterEditorPageState();
}

class _FilterEditorPageState extends ConsumerState<FilterEditorPage> {
  final _nameController = TextEditingController();
  final _includeKeywordController = TextEditingController();
  final _excludeKeywordController = TextEditingController();

  List<String> _includeKeywords = [];
  List<String> _excludeKeywords = [];
  FilterMatchMode _matchMode = FilterMatchMode.any;
  Set<String> _selectedMediaTypes = {};
  Set<String> _selectedFeedTypes = {};
  bool _matchWholeWord = false;
  bool _isLoading = true;
  bool _unavailable = false;
  SearchOptions? _searchOptions;
  bool _repairingSearch = false;
  bool _isSaving = false;
  bool _actionsEnabled = false;
  bool _addToLater = false;
  Set<int> _selectedActionTagIds = {};
  List<Tag> _actionTags = [];
  int? _actionAccountId;
  bool _accountResolved = false;
  FilterActionPreview? _preview;
  bool _previewLoading = false;
  bool _previewFailed = false;
  int _previewRequest = 0;

  bool get _isEditing => widget.filterId != null;
  SavedSearch? get _draftSearch => _searchOptions == null
      ? null
      : SavedSearch(_includeKeywordController.text.trim(), _searchOptions!);
  bool get _canUseDraft =>
      !_isLoading && !_unavailable && (_draftSearch?.isValid ?? true);

  bool get _sameAccount =>
      mounted &&
      !_unavailable &&
      ref.read(accountSwitchProvider) == _actionAccountId;

  @override
  void initState() {
    super.initState();
    if (widget.search != null) {
      _nameController.text = widget.search!.query;
      _includeKeywordController.text = widget.search!.query;
      _searchOptions = widget.search!.options;
    }
    _loadFilter();
  }

  void _showUnavailable() {
    setState(() {
      _clearPreview();
      _unavailable = true;
      _isLoading = false;
    });
  }

  Future<void> _loadFilter() async {
    try {
      _actionAccountId =
          await ref.read(accountSwitchProvider.notifier).resolve();
      if (!mounted) return;
      _accountResolved = true;
      if (!_sameAccount) return _showUnavailable();
      final id = widget.filterId;
      if (id == null) {
        setState(() => _isLoading = false);
        return;
      }
      final filter = await ref.read(filterByIdProvider(id).future);
      if (!mounted) return;
      if (!_sameAccount ||
          filter == null ||
          filter.accountId != _actionAccountId) {
        return _showUnavailable();
      }
      final actionService = ref.read(filterActionServiceProvider);
      final actionConfig = await actionService.loadConfig(
        accountId: _actionAccountId,
        filterId: id,
      );
      if (!_sameAccount) return;
      final actionTags =
          await actionService.listSelectableTags(_actionAccountId);
      if (!_sameAccount) return;
      setState(() {
        _nameController.text = filter.name;
        if (filter.savedSearch != null) {
          try {
            final saved = SavedSearch.decode(filter.savedSearch!);
            _includeKeywordController.text = saved.query;
            _searchOptions = saved.options;
          } on InvalidSavedSearch {
            // Keep the search form open. An empty keyword filter matches every row.
            _repairingSearch = true;
            _includeKeywordController.clear();
            _searchOptions = const SearchOptions();
          }
        }
        _includeKeywords = List.from(filter.includeKeywordsList);
        _excludeKeywords = List.from(filter.excludeKeywordsList);
        _matchMode = filter.matchMode;
        _selectedMediaTypes = Set.from(filter.mediaTypesList);
        _selectedFeedTypes = Set.from(filter.feedTypesList);
        _matchWholeWord = filter.matchWholeWord;
        _actionsEnabled = actionConfig.enabled;
        _addToLater = actionConfig.addToLater;
        _selectedActionTagIds = actionConfig.tagIds.toSet();
        _actionTags = actionTags;
        _isLoading = false;
      });
      unawaited(_loadPreview());
    } catch (_) {
      if (mounted) _showUnavailable();
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    _includeKeywordController.dispose();
    _excludeKeywordController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = ReederTheme.of(context);
    ref.listen(accountSwitchProvider, (previous, next) {
      if (!_accountResolved && previous == null) return;
      if (next == _actionAccountId || _unavailable) return;
      _showUnavailable();
      if (ModalRoute.of(context)?.isCurrent == true &&
          GoRouter.maybeOf(context)?.canPop() == true) {
        context.pop();
      }
    });
    final l10n = AppLocalizations.of(context)!;

    return ReederScaffold(
      navBar: ReederNavBar(
        title: _isEditing ? l10n.editFilter : l10n.newFilterTitle,
        showBackButton: true,
        onBack: () => context.pop(),
        actions: [
          ReederButton.text(
            label: l10n.save,
            disabled: _isSaving || !_canUseDraft,
            onPressed: _saveFilter,
          ),
        ],
      ),
      body: _unavailable
          ? Center(child: Text(FilterEditorStrings.of(context).unavailable))
          : _isLoading
              ? const ShimmerLoading()
              : _buildForm(theme, l10n),
    );
  }

  Widget _buildForm(ReederThemeData theme, AppLocalizations l10n) {
    final editorStrings = FilterEditorStrings.of(context);
    return ListView(
      padding: const EdgeInsets.symmetric(
        vertical: AppDimensions.spacing,
      ),
      children: [
        // ─── Name ─────────────────────────────────────────
        ReederSectionHeader(title: l10n.name),
        Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppDimensions.listItemPaddingH,
          ),
          child: ReederTextField(
            controller: _nameController,
            placeholder: l10n.filterName,
          ),
        ),

        if (_searchOptions != null) ...[
          ReederSectionHeader(title: l10n.search),
          if (_repairingSearch && !_canUseDraft)
            Padding(
              padding: const EdgeInsets.symmetric(
                  horizontal: AppDimensions.listItemPaddingH),
              child: Text(editorStrings.invalidSearch,
                  style: theme.typography.body),
            ),
          Padding(
              padding: const EdgeInsets.symmetric(
                  horizontal: AppDimensions.listItemPaddingH),
              child: ReederTextField(
                  controller: _includeKeywordController,
                  placeholder: l10n.searchArticles,
                  onChanged: (_) => setState(_clearPreview))),
          ReederListTile(
              title: l10n.searchFilters,
              showDisclosure: true,
              onTap: () async {
                final options = await chooseSearchOptions(
                    context,
                    _searchOptions!,
                    ref.read(sourceListControllerProvider).valueOrNull);
                if (mounted && options != null) {
                  setState(() {
                    _searchOptions = options;
                    _clearPreview();
                  });
                }
              }),
        ] else ...[
          // ─── Include Keywords ─────────────────────────────
          ReederSectionHeader(title: l10n.includeKeywords),
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppDimensions.listItemPaddingH,
            ),
            child: Text(
              l10n.includeKeywordsDesc,
              style: theme.typography.caption.copyWith(
                color: theme.secondaryTextColor,
              ),
            ),
          ),
          const SizedBox(height: AppDimensions.spacingS),
          _buildKeywordInput(
            controller: _includeKeywordController,
            keywords: _includeKeywords,
            onAdd: (keyword) {
              setState(() {
                _includeKeywords.add(keyword);
                _clearPreview();
              });
            },
            onRemove: (index) {
              setState(() {
                _includeKeywords.removeAt(index);
                _clearPreview();
              });
            },
            theme: theme,
            l10n: l10n,
          ),

          // ─── Exclude Keywords ─────────────────────────────
          ReederSectionHeader(title: l10n.excludeKeywords),
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppDimensions.listItemPaddingH,
            ),
            child: Text(
              l10n.excludeKeywordsDesc,
              style: theme.typography.caption.copyWith(
                color: theme.secondaryTextColor,
              ),
            ),
          ),
          const SizedBox(height: AppDimensions.spacingS),
          _buildKeywordInput(
            controller: _excludeKeywordController,
            keywords: _excludeKeywords,
            onAdd: (keyword) {
              setState(() {
                _excludeKeywords.add(keyword);
                _clearPreview();
              });
            },
            onRemove: (index) {
              setState(() {
                _excludeKeywords.removeAt(index);
                _clearPreview();
              });
            },
            theme: theme,
            l10n: l10n,
          ),

          // ─── Media Types ──────────────────────────────────
          ReederSectionHeader(title: l10n.contentTypes),
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppDimensions.listItemPaddingH,
            ),
            child: Text(
              l10n.contentTypesDesc,
              style: theme.typography.caption.copyWith(
                color: theme.secondaryTextColor,
              ),
            ),
          ),
          const SizedBox(height: AppDimensions.spacingS),
          _buildChipGroup(
            options: ContentType.values.map((t) => t.name).toList(),
            labels: [l10n.article, l10n.audio, l10n.video, l10n.image],
            selected: _selectedMediaTypes,
            onToggle: (value) {
              setState(() {
                if (_selectedMediaTypes.contains(value)) {
                  _selectedMediaTypes.remove(value);
                } else {
                  _selectedMediaTypes.add(value);
                }
                _clearPreview();
              });
            },
            theme: theme,
          ),

          // ─── Feed Types ───────────────────────────────────
          ReederSectionHeader(title: l10n.feedTypes),
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppDimensions.listItemPaddingH,
            ),
            child: Text(
              l10n.feedTypesDesc,
              style: theme.typography.caption.copyWith(
                color: theme.secondaryTextColor,
              ),
            ),
          ),
          const SizedBox(height: AppDimensions.spacingS),
          _buildChipGroup(
            options: FeedType.values.map((t) => t.name).toList(),
            labels: [l10n.blog, l10n.podcast, l10n.video, l10n.mixed],
            selected: _selectedFeedTypes,
            onToggle: (value) {
              setState(() {
                if (_selectedFeedTypes.contains(value)) {
                  _selectedFeedTypes.remove(value);
                } else {
                  _selectedFeedTypes.add(value);
                }
                _clearPreview();
              });
            },
            theme: theme,
          ),

          // ─── Options ──────────────────────────────────────
          ReederSectionHeader(title: l10n.options),
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppDimensions.listItemPaddingH,
              vertical: AppDimensions.spacingS,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  editorStrings.matchModeTitle,
                  style: theme.typography.body.copyWith(
                    color: theme.primaryTextColor,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  editorStrings.matchModeDescription,
                  style: theme.typography.caption.copyWith(
                    color: theme.secondaryTextColor,
                  ),
                ),
              ],
            ),
          ),
          _buildChipGroup(
            options: FilterMatchMode.values.map((m) => m.name).toList(),
            labels: [editorStrings.matchAnyLabel, editorStrings.matchAllLabel],
            selected: {_matchMode.name},
            onToggle: (value) {
              setState(() {
                _matchMode = value == FilterMatchMode.all.name
                    ? FilterMatchMode.all
                    : FilterMatchMode.any;
                _clearPreview();
              });
            },
            theme: theme,
          ),
          const SizedBox(height: AppDimensions.spacingS),
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppDimensions.listItemPaddingH,
              vertical: AppDimensions.spacingS,
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        l10n.matchWholeWords,
                        style: theme.typography.body.copyWith(
                          color: theme.primaryTextColor,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        l10n.matchWholeWordsDesc,
                        style: theme.typography.caption.copyWith(
                          color: theme.secondaryTextColor,
                        ),
                      ),
                    ],
                  ),
                ),
                ReederSwitch(
                  value: _matchWholeWord,
                  onChanged: (value) {
                    setState(() {
                      _matchWholeWord = value;
                      _clearPreview();
                    });
                  },
                ),
              ],
            ),
          ),
        ],

        // ─── Match Preview (before saving) ────────────────
        _buildPreviewSection(theme),

        // ─── Auto Actions (saved filters only) ────────────
        if (_isEditing) _buildActionSection(theme),

        // ─── Delete Button (edit mode only) ───────────────
        if (_isEditing) ...[
          const SizedBox(height: AppDimensions.spacingXL),
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppDimensions.listItemPaddingH,
            ),
            child: GestureDetector(
              onTap: _confirmDelete,
              behavior: HitTestBehavior.opaque,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  vertical: AppDimensions.spacingM,
                ),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(AppDimensions.radiusM),
                  border: Border.all(
                    color: theme.destructiveColor,
                    width: 1,
                  ),
                ),
                child: Text(
                  l10n.deleteFilter,
                  style: theme.typography.button.copyWith(
                    color: theme.destructiveColor,
                  ),
                ),
              ),
            ),
          ),
        ],

        const SizedBox(height: AppDimensions.spacingXXL),
      ],
    );
  }

  /// Builds a keyword input field with chip display.
  Widget _buildKeywordInput({
    required TextEditingController controller,
    required List<String> keywords,
    required void Function(String) onAdd,
    required void Function(int) onRemove,
    required ReederThemeData theme,
    required AppLocalizations l10n,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppDimensions.listItemPaddingH,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Keyword chips
          if (keywords.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: AppDimensions.spacingS),
              child: Wrap(
                spacing: AppDimensions.spacingS,
                runSpacing: AppDimensions.spacingS,
                children: [
                  for (int i = 0; i < keywords.length; i++)
                    _KeywordChip(
                      label: keywords[i],
                      onRemove: () => onRemove(i),
                      theme: theme,
                    ),
                ],
              ),
            ),

          // Input field
          ReederTextField(
            controller: controller,
            placeholder: l10n.addKeyword,
            onSubmitted: (value) {
              final keyword = value.trim();
              if (keyword.isNotEmpty && !keywords.contains(keyword)) {
                onAdd(keyword);
                controller.clear();
              }
            },
          ),
        ],
      ),
    );
  }

  /// Builds a group of selectable chips.
  Widget _buildChipGroup({
    required List<String> options,
    required List<String> labels,
    required Set<String> selected,
    required void Function(String) onToggle,
    required ReederThemeData theme,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppDimensions.listItemPaddingH,
      ),
      child: Wrap(
        spacing: AppDimensions.spacingS,
        runSpacing: AppDimensions.spacingS,
        children: [
          for (int i = 0; i < options.length; i++)
            _SelectableChip(
              label: labels[i],
              isSelected: selected.contains(options[i]),
              onTap: () => onToggle(options[i]),
              theme: theme,
            ),
        ],
      ),
    );
  }

  Filter _draftFilter() {
    return Filter(
      id: widget.filterId ?? 0,
      name: _nameController.text.trim(),
      accountId: _actionAccountId,
      savedSearch: _draftSearch?.encode(),
      includeKeywords:
          encodeFilterIncludeKeywords(_includeKeywords, _matchMode),
      excludeKeywords: jsonEncode(_excludeKeywords),
      mediaTypes: jsonEncode(_selectedMediaTypes.toList()),
      feedTypes: jsonEncode(_selectedFeedTypes.toList()),
      matchWholeWord: _matchWholeWord,
      sortOrder: 0,
      createdAt: DateTime.fromMillisecondsSinceEpoch(0),
      updatedAt: DateTime.fromMillisecondsSinceEpoch(0),
    );
  }

  /// Drops any shown preview because the draft rules changed.
  void _clearPreview() {
    _previewRequest++;
    _preview = null;
    _previewFailed = false;
  }

  Future<void> _loadPreview() async {
    if (!_sameAccount || !_canUseDraft || _previewLoading) return;
    final request = ++_previewRequest;
    final criteria = _draftFilter();
    setState(() {
      _previewLoading = true;
      _previewFailed = false;
    });
    try {
      final preview =
          await ref.read(filterActionServiceProvider).previewMatches(
                accountId: _actionAccountId,
                criteria: criteria,
              );
      if (!_sameAccount || request != _previewRequest) return;
      setState(() => _preview = preview);
    } catch (_) {
      if (!mounted || request != _previewRequest) return;
      setState(() => _previewFailed = true);
    } finally {
      if (mounted) setState(() => _previewLoading = false);
    }
  }

  Widget _buildPreviewSection(ReederThemeData theme) {
    final strings = FilterEditorStrings.of(context);
    final captionStyle =
        theme.typography.caption.copyWith(color: theme.secondaryTextColor);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ReederSectionHeader(title: strings.previewSectionTitle),
        Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppDimensions.listItemPaddingH,
          ),
          child: Text(strings.previewDescription, style: captionStyle),
        ),
        const SizedBox(height: AppDimensions.spacingS),
        Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppDimensions.listItemPaddingH,
          ),
          child: Row(
            children: [
              ReederButton.text(
                label: strings.previewButton,
                disabled: _previewLoading || !_canUseDraft,
                onPressed: _loadPreview,
              ),
              const SizedBox(width: AppDimensions.spacingM),
              if (_previewLoading)
                Flexible(
                    child: Text(strings.previewLoading, style: captionStyle)),
            ],
          ),
        ),
        if (_previewFailed)
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppDimensions.listItemPaddingH,
            ),
            child: Text(strings.previewError, style: captionStyle),
          )
        else if (_preview != null)
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppDimensions.listItemPaddingH,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SizedBox(height: AppDimensions.spacingS),
                Text(
                  strings.previewCount(_preview!.matchCount),
                  style: captionStyle,
                ),
                if (_preview!.sampleTitles.isEmpty)
                  Text(strings.noMatches, style: captionStyle)
                else ...[
                  const SizedBox(height: AppDimensions.spacingXS),
                  Text(strings.previewSamples, style: captionStyle),
                  for (final title in _preview!.sampleTitles)
                    Text('• $title', style: captionStyle),
                ],
              ],
            ),
          ),
      ],
    );
  }

  Widget _buildActionSection(ReederThemeData theme) {
    final strings = FilterActionStrings.of(context);
    final captionStyle =
        theme.typography.caption.copyWith(color: theme.secondaryTextColor);
    final bodyStyle =
        theme.typography.body.copyWith(color: theme.primaryTextColor);

    Widget switchRow({
      required String title,
      required String? subtitle,
      required bool value,
      required ValueChanged<bool> onChanged,
    }) {
      return Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppDimensions.listItemPaddingH,
          vertical: AppDimensions.spacingS,
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: bodyStyle),
                  if (subtitle != null) ...[
                    const SizedBox(height: 2),
                    Text(subtitle, style: captionStyle),
                  ],
                ],
              ),
            ),
            ReederSwitch(value: value, onChanged: onChanged),
          ],
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ReederSectionHeader(title: strings.sectionTitle),
        Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppDimensions.listItemPaddingH,
          ),
          child: Text(strings.sectionDescription, style: captionStyle),
        ),
        const SizedBox(height: AppDimensions.spacingS),
        switchRow(
          title: strings.enableLabel,
          subtitle: strings.enableDescription,
          value: _actionsEnabled,
          onChanged: (value) => setState(() => _actionsEnabled = value),
        ),
        switchRow(
          title: strings.laterLabel,
          subtitle: strings.saveHint,
          value: _addToLater,
          onChanged: (value) => setState(() => _addToLater = value),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppDimensions.listItemPaddingH,
          ),
          child: Text(strings.privateTagsLabel, style: bodyStyle),
        ),
        const SizedBox(height: AppDimensions.spacingS),
        if (_actionTags.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppDimensions.listItemPaddingH,
            ),
            child: Text(strings.noPrivateTags, style: captionStyle),
          )
        else
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppDimensions.listItemPaddingH,
            ),
            child: Wrap(
              spacing: AppDimensions.spacingS,
              runSpacing: AppDimensions.spacingS,
              children: [
                for (final tag in _actionTags)
                  _SelectableChip(
                    label: tag.name,
                    isSelected: _selectedActionTagIds.contains(tag.id),
                    onTap: () => setState(() {
                      if (!_selectedActionTagIds.remove(tag.id)) {
                        _selectedActionTagIds.add(tag.id);
                      }
                    }),
                    theme: theme,
                  ),
              ],
            ),
          ),
        const SizedBox(height: AppDimensions.spacingM),
      ],
    );
  }

  /// Saves the filter (create or update).
  Future<void> _saveFilter() async {
    if (!_sameAccount || !_canUseDraft || _isSaving) return;
    final l10n = AppLocalizations.of(context)!;
    final search = _draftSearch;
    final name = _nameController.text.trim();
    if (name.isEmpty) {
      _showError(l10n.pleaseEnterFilterName);
      return;
    }

    setState(() => _isSaving = true);

    try {
      final notifier = ref.read(filtersProvider.notifier);

      if (_isEditing) {
        await notifier.updateFilter(
          widget.filterId!,
          search: search,
          name: name,
          includeKeywords: _includeKeywords,
          matchMode: _matchMode,
          excludeKeywords: _excludeKeywords,
          mediaTypes: _selectedMediaTypes.toList(),
          feedTypes: _selectedFeedTypes.toList(),
          matchWholeWord: _matchWholeWord,
        );
        if (!_sameAccount) return;
        await ref.read(filterActionServiceProvider).saveConfig(
              accountId: _actionAccountId,
              filterId: widget.filterId!,
              enabled: _actionsEnabled,
              tagIds: _selectedActionTagIds.toList(),
              addToLater: _addToLater,
            );
      } else {
        await notifier.createFilter(
          search: search,
          name: name,
          includeKeywords: _includeKeywords,
          matchMode: _matchMode,
          excludeKeywords: _excludeKeywords,
          mediaTypes: _selectedMediaTypes.toList(),
          feedTypes: _selectedFeedTypes.toList(),
          matchWholeWord: _matchWholeWord,
        );
      }

      if (mounted && _sameAccount) context.pop(true);
    } catch (e) {
      if (_sameAccount) _showError(l10n.failedToSaveFilter(e.toString()));
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  /// Shows a delete confirmation dialog.
  void _confirmDelete() {
    final l10n = AppLocalizations.of(context)!;
    ReederDialog.show(
      context: context,
      builder: (ctx) => ReederDialog(
        title: l10n.deleteFilter,
        message: l10n.deleteFilterConfirm(_nameController.text),
        actions: [
          ReederDialogAction(
            label: l10n.cancel,
            isDefault: true,
          ),
          ReederDialogAction(
            label: l10n.delete,
            isDestructive: true,
            onPressed: () async {
              if (!_sameAccount) return;
              // ReederDialog dismisses itself after invoking the action.
              final navigator = Navigator.of(context);
              await ref
                  .read(filtersProvider.notifier)
                  .deleteFilter(widget.filterId!);
              if (_sameAccount) navigator.pop(true);
            },
          ),
        ],
      ),
    );
  }

  void _showError(String message) {
    final l10n = AppLocalizations.of(context)!;
    ReederDialog.show(
      context: context,
      builder: (ctx) => ReederDialog(
        title: l10n.error,
        message: message,
        actions: [
          ReederDialogAction(label: l10n.ok, isDefault: true),
        ],
      ),
    );
  }
}

/// A removable keyword chip.
class _KeywordChip extends StatelessWidget {
  final String label;
  final VoidCallback onRemove;
  final ReederThemeData theme;

  const _KeywordChip({
    required this.label,
    required this.onRemove,
    required this.theme,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppDimensions.spacingM,
        vertical: AppDimensions.spacingXS,
      ),
      decoration: BoxDecoration(
        color: theme.accentColor.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(AppDimensions.radiusS),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            style: theme.typography.caption.copyWith(
              color: theme.accentColor,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(width: 4),
          GestureDetector(
            onTap: onRemove,
            behavior: HitTestBehavior.opaque,
            child: Text(
              '✕',
              style: TextStyle(
                fontSize: 12,
                color: theme.accentColor,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// A selectable chip for type filtering.
class _SelectableChip extends StatelessWidget {
  final String label;
  final bool isSelected;
  final VoidCallback onTap;
  final ReederThemeData theme;

  const _SelectableChip({
    required this.label,
    required this.isSelected,
    required this.onTap,
    required this.theme,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.symmetric(
          horizontal: AppDimensions.spacingM,
          vertical: AppDimensions.spacingS,
        ),
        decoration: BoxDecoration(
          color:
              isSelected ? theme.accentColor : theme.secondaryBackgroundColor,
          borderRadius: BorderRadius.circular(AppDimensions.radiusM),
          border: Border.all(
            color: isSelected ? theme.accentColor : theme.separatorColor,
            width: 1,
          ),
        ),
        child: Text(
          label,
          style: theme.typography.caption.copyWith(
            color:
                isSelected ? const Color(0xFFFFFFFF) : theme.primaryTextColor,
            fontWeight: isSelected ? FontWeight.w600 : FontWeight.normal,
          ),
        ),
      ),
    );
  }
}
