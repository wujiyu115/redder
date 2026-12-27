enum SubscriptionMoveFailure implements Exception {
  unknownFolder,
  multipleFolders,
  unconfirmed,
}

/// Feedly and Inoreader expose the first category as the local folder.
class SubscriptionMove {
  SubscriptionMove(this.current, this.destination, {required String segment}) {
    final id = RegExp('^user/[^/]+/$segment/.+');
    if (current.any((value) => !id.hasMatch(value)) ||
        current.toSet().length != current.length ||
        (destination != null && !id.hasMatch(destination!))) {
      throw SubscriptionMoveFailure.unknownFolder;
    }
    if (destination == null && current.length > 1) {
      throw SubscriptionMoveFailure.multipleFolders;
    }
  }

  final List<String> current;
  final String? destination;

  bool get unchanged => current.firstOrNull == destination;
  List<String> get updated => [
        if (destination != null) destination!,
        ...current.skip(1).where((id) => id != destination),
      ];
}

void verifySubscriptionCategories(
    Iterable<String> categories, List<String> expected) {
  if (categories.firstOrNull != expected.firstOrNull ||
      categories.length != expected.length ||
      !categories.toSet().containsAll(expected)) {
    throw SubscriptionMoveFailure.unconfirmed;
  }
}
