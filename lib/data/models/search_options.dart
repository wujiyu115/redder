enum SearchField { all, title, summary, content }

class SearchOptions {
  final SearchField field;
  final int? feedId;
  final int? folderId;
  final int? tagId;
  final int days;
  final bool starred;
  final bool unread;

  const SearchOptions(
      {this.field = SearchField.all,
      this.feedId,
      this.folderId,
      this.tagId,
      this.days = 0,
      this.starred = false,
      this.unread = false});

  bool get active =>
      field != SearchField.all ||
      feedId != null ||
      folderId != null ||
      tagId != null ||
      days > 0 ||
      starred ||
      unread;
}
