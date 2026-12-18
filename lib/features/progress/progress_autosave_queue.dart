import 'dart:async';
import 'dart:collection';

/// Serialises progress edits. Failed edits stay at the front of the queue;
/// retrying saves them before any newer edits, in the original order.
class ProgressAutosaveQueue<T> {
  ProgressAutosaveQueue({
    required Future<void> Function(T) write,
    void Function()? onChanged,
  }) : _write = write,
       _onChanged = onChanged;

  final Future<void> Function(T) _write;
  void Function()? _onChanged;
  final Queue<T> _pending = Queue<T>();
  Future<void>? _active;
  Object? _error;

  bool get hasPending => _pending.isNotEmpty;
  bool get isSaving => _active != null;
  Object? get error => _error;

  Future<void> enqueue(T change) {
    _pending.addLast(change);
    _onChanged?.call();
    return _start();
  }

  Future<void> retry() {
    if (_active != null) return _active!;
    _error = null;
    return _start();
  }

  /// Stop notifying a disposed screen, but allow already queued writes to finish.
  void detach() => _onChanged = null;

  Future<void> _start() {
    if (_active != null) return _active!;
    if (_error != null || _pending.isEmpty) return Future<void>.value();

    final completion = Completer<void>();
    _active = completion.future;
    _onChanged?.call();
    unawaited(_drain(completion));
    return completion.future;
  }

  Future<void> _drain(Completer<void> completion) async {
    try {
      while (_pending.isNotEmpty) {
        try {
          await _write(_pending.first);
        } catch (error) {
          _error = error;
          break;
        }
        _pending.removeFirst();
      }
    } finally {
      _active = null;
      completion.complete();
      _onChanged?.call();
    }
  }
}
