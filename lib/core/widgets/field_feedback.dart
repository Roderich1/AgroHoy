import 'dart:async';

import 'package:flutter/services.dart';

/// Triggers a light haptic impact after a successful save/confirmation action.
/// Safely ignored on platforms or test bindings without haptic support.
void triggerSuccessHaptic() {
  try {
    unawaited(HapticFeedback.lightImpact().catchError((_) {}));
  } catch (_) {
    // Ignore missing platform channel in tests/desktop.
  }
}

/// Triggers a medium haptic impact for destructive/discard confirmations and
/// critical warnings. Safely ignored on unsupported platforms or tests.
void triggerWarningHaptic() {
  try {
    unawaited(HapticFeedback.mediumImpact().catchError((_) {}));
  } catch (_) {
    // Ignore missing platform channel in tests/desktop.
  }
}
