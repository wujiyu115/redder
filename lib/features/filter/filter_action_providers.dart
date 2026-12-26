import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/services/filter_action_service.dart';

/// App-wide filter auto-action service.
final filterActionServiceProvider = Provider<FilterActionService>((ref) {
  return FilterActionService();
});
