import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../data/models/feed_item.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/providers/account_provider.dart';
import '../../shared/widgets/reeder_button.dart';
import '../../shared/widgets/reeder_dialog.dart';
import '../../shared/widgets/reeder_list_tile.dart';
import '../../shared/widgets/reeder_toast.dart';
import '../article_list/article_list_controller.dart';
import '../settings/settings_list.dart';
import 'home_layout.dart';

extension SmartListLabel on SmartList {
  String label(AppLocalizations text) => switch (this) {
        SmartList.short => text.shortReads,
        SmartList.deep => text.deepReads,
        SmartList.resume => text.resumeList,
        SmartList.commute => text.commuteList,
        SmartList.weekend => text.weekendList,
        SmartList.favorites => text.recentFavorites,
        SmartList.offline => text.offlineAvailable,
      };
}

class SmartListsButton extends ConsumerWidget {
  const SmartListsButton(this.account, {super.key});
  final int? account;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = AppLocalizations.of(context)!;
    return ReederButton.icon(
        label: text.smartLists,
        icon: const Icon(CupertinoIcons.list_bullet),
        onPressed: () async {
          var editing = false;
          final selected = await ReederDialog.show<SmartList>(
              context: context,
              builder: (dialog) => StatefulBuilder(
                  builder: (ctx, update) =>
                      Consumer(builder: (context, ref, _) {
                        final layout =
                            ref.watch(homeLayoutProvider(account)).valueOrNull;
                        return ReederDialog(
                            width: 380,
                            title: text.smartLists,
                            content: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (layout != null)
                                    for (final list in SmartList.values)
                                      if (editing)
                                        SettingsToggle(
                                            title: list.label(text),
                                            value: layout.visible(list),
                                            onChanged: (value) async {
                                              if (ref.read(
                                                      accountSwitchProvider) !=
                                                  account) {
                                                return;
                                              }
                                              try {
                                                await layout.setVisible(
                                                    list, value);
                                                if (context.mounted) {
                                                  ref.invalidate(
                                                      homeLayoutProvider(
                                                          account));
                                                }
                                              } catch (_) {
                                                if (context.mounted) {
                                                  ReederToast.show(context,
                                                      text.homeSaveFailed,
                                                      isError: true);
                                                }
                                              }
                                            })
                                      else if (layout.visible(list))
                                        ReederListTile(
                                            title: list.label(text),
                                            showDisclosure: true,
                                            onTap: () =>
                                                Navigator.pop(dialog, list)),
                                  ReederButton.text(
                                      label: editing
                                          ? text.ok
                                          : text.manageSmartLists,
                                      onPressed: () =>
                                          update(() => editing = !editing)),
                                ]),
                            actions: [ReederDialogAction(label: text.cancel)]);
                      })));
          if (!context.mounted ||
              selected == null ||
              ref.read(accountSwitchProvider) != account) {
            return;
          }
          ref.invalidate(articleListControllerProvider(selected.timeline));
          context.push('/timeline/${selected.timeline}');
        });
  }
}
