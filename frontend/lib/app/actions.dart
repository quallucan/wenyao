import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

final class AppActionRegistry extends ChangeNotifier {
  final _actions = <String, VoidCallback>{};
  String scope = 'dictionary';
  VoidCallback register(String name, VoidCallback callback, {String? scope}) {
    final key = '${scope ?? this.scope}:$name';
    _actions[key] = callback;
    return () {
      if (identical(_actions[key], callback)) _actions.remove(key);
    };
  }

  bool invoke(String name) {
    final callback = _actions['$scope:$name'] ?? _actions['global:$name'];
    if (callback == null) return false;
    callback();
    return true;
  }

  void notify() => notifyListeners();
}

final appActionRegistryProvider = ChangeNotifierProvider<AppActionRegistry>(
  (ref) => AppActionRegistry(),
);

abstract final class AppActions {
  static const focus = 'focus';
  static const submit = 'submit';
  static const cancel = 'cancel';
  static const language = 'language';
  static const copyBody = 'copyBody';
  static const copyFull = 'copyFull';
  static const drawer = 'drawer';
  static const save = 'save';
  static const rename = 'rename';
}
