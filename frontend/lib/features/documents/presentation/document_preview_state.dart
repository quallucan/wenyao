import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Whether the selected document occupies the full workspace preview surface.
final documentFullPreviewProvider = StateProvider<bool>((ref) => false);
