import 'package:flutter/widgets.dart';

import '../../data/models/search_options.dart';
import '../../data/models/tag.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/widgets/reeder_dialog.dart';
import '../../shared/widgets/reeder_list_tile.dart';
import '../../shared/widgets/reeder_option_tile.dart';
import '../settings/settings_list.dart';
import '../source_list/source_list_controller.dart';

Future<SearchOptions?> chooseSearchOptions(
    BuildContext context, SearchOptions current, SourceListState? sources) {
  final text = AppLocalizations.of(context)!;
  var field = current.field;
  var days = current.days;
  var feedId = current.feedId;
  var folderId = current.folderId;
  var tagId = current.tagId;
  var starred = current.starred;
  var unread = current.unread;
  final fields = {
    SearchField.all: text.all,
    SearchField.title: text.searchTitle,
    SearchField.summary: text.searchSummary,
    SearchField.content: text.searchContent
  };
  final feeds = <int, String>{
    if (sources != null)
      for (final f in sources.feeds) f.id: f.title
  };
  final folders = <int, String>{
    if (sources != null)
      for (final f in sources.folders) f.id: f.name
  };
  final tags = <int, String>{};
  if (sources != null) {
    for (final tag in sources.tags) {
      if (tag.isBuiltIn && tag.name == TagNames.favoritesName) continue;
      tags[tag.id] = tag.isBuiltIn && tag.name == TagNames.laterName
          ? text.later
          : tag.name;
    }
  }
  return ReederDialog.show<SearchOptions>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, update) {
            Widget source(String label, Map<int, String> options, int? value,
                    ValueChanged<int?> change) =>
                ReederListTile(
                    title: label,
                    subtitle: options[value] ?? text.all,
                    showDisclosure: true,
                    onTap: () async {
                      final ids = [0, ...options.keys];
                      final result = await ReederDialog.show<int>(
                          context: ctx,
                          builder: (dialog) => ReederDialog(
                              title: label,
                              content: SizedBox(
                                  height: MediaQuery.sizeOf(dialog).height * .5,
                                  width: double.maxFinite,
                                  child: ListView.builder(
                                      itemCount: ids.length,
                                      itemBuilder: (_, i) => ReederOptionTile(
                                          label: options[ids[i]] ?? text.all,
                                          isSelected: ids[i] == (value ?? 0),
                                          onTap: () => Navigator.pop(
                                              dialog, ids[i]))))));
                      if (ctx.mounted && result != null) {
                        update(() => change(result == 0 ? null : result));
                      }
                    });
            return ReederDialog(
                width: 380,
                title: text.searchFilters,
                content: Column(mainAxisSize: MainAxisSize.min, children: [
                  SettingsPicker<SearchField>(
                      title: text.searchScope,
                      value: field,
                      options: SearchField.values,
                      label: (f) => fields[f]!,
                      onChanged: (v) => update(() => field = v)),
                  if (feeds.isNotEmpty)
                    source(text.feeds, feeds, feedId, (v) {
                      feedId = v;
                      if (v != null) folderId = null;
                    }),
                  if (folders.isNotEmpty)
                    source(text.searchFolder, folders, folderId, (v) {
                      folderId = v;
                      if (v != null) feedId = null;
                    }),
                  if (tags.isNotEmpty)
                    source(text.tags, tags, tagId, (v) => tagId = v),
                  SettingsPicker<int>(
                      title: text.searchDates,
                      value: days,
                      options: const [
                        0,
                        SearchOptions.thisWeek,
                        1,
                        7,
                        30,
                        90,
                        365
                      ],
                      label: (n) => n == 0
                          ? text.all
                          : n == SearchOptions.thisWeek
                              ? text.thisWeek
                              : text.dayCount(n),
                      onChanged: (v) => update(() => days = v)),
                  SettingsToggle(
                      title: text.favorite,
                      value: starred,
                      onChanged: (v) => update(() => starred = v)),
                  SettingsToggle(
                      title: text.unread,
                      value: unread,
                      onChanged: (v) => update(() => unread = v)),
                  ReederOptionTile(
                      label: text.reset,
                      isSelected: false,
                      onTap: () => Navigator.pop(ctx, const SearchOptions())),
                ]),
                actions: [
                  ReederDialogAction(label: text.cancel),
                  ReederDialogAction(
                      label: text.ok,
                      value: SearchOptions(
                          field: field,
                          feedId: feedId,
                          folderId: folderId,
                          tagId: tagId,
                          days: days,
                          starred: starred,
                          unread: unread),
                      isDefault: true)
                ]);
          }));
}
