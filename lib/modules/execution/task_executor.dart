import 'dart:async';

/// 自动化任务事件。
class TaskEvent {
  final String type; // log | progress | finished | error
  final String message;
  final Map<String, dynamic>? data;

  const TaskEvent(this.type, this.message, [this.data]);
}

/// 任务执行器统一接口：本地执行与（未来的）远程执行共用。
///
/// 远程协议约定（v1 仅定义，不实现）：
/// - `POST {baseUrl}/api/tasks/start`  body: `{"type": "seat|zhs|run", "payload": {...}}`
/// - `POST {baseUrl}/api/tasks/stop`   body: `{"taskId": "..."}`
/// - `GET  {baseUrl}/api/tasks/events?taskId=...`  SSE 流，每行一个 TaskEvent JSON
/// - 认证：`Authorization: Bearer <token>`
abstract class TaskExecutor {
  bool get isRunning;
  Stream<TaskEvent> get events;

  Future<void> start(String type, Map<String, dynamic> payload);
  Future<void> stop();
  Future<void> dispose();
}

/// 本地执行器：把任意异步任务包装为统一事件流。
class LocalTaskExecutor implements TaskExecutor {
  LocalTaskExecutor(this._runner);

  final Future<void> Function(TaskExecutor executor) _runner;
  final StreamController<TaskEvent> _events =
      StreamController<TaskEvent>.broadcast();
  bool _running = false;

  @override
  bool get isRunning => _running;

  @override
  Stream<TaskEvent> get events => _events.stream;

  void log(String message) {
    if (!_events.isClosed) _events.add(TaskEvent('log', message));
  }

  void progress(String message, {Map<String, dynamic>? data}) {
    if (!_events.isClosed) _events.add(TaskEvent('progress', message, data));
  }

  @override
  Future<void> start(String type, Map<String, dynamic> payload) async {
    if (_running) return;
    _running = true;
    try {
      await _runner(this);
      if (!_events.isClosed) {
        _events.add(const TaskEvent('finished', '任务已完成'));
      }
    } catch (e) {
      if (!_events.isClosed) _events.add(TaskEvent('error', '$e'));
    } finally {
      _running = false;
    }
  }

  @override
  Future<void> stop() async {
    // 由具体任务在 runner 内部响应停止信号
  }

  @override
  Future<void> dispose() async {
    await _events.close();
  }
}

/// 远程执行器占位：v1 仅保留接口约定，调用会直接提示未实现。
class RemoteTaskExecutor implements TaskExecutor {
  RemoteTaskExecutor({required this.baseUrl, this.token = ''});

  final String baseUrl;
  final String token;
  final _events = StreamController<TaskEvent>.broadcast();

  @override
  bool get isRunning => false;

  @override
  Stream<TaskEvent> get events => _events.stream;

  @override
  Future<void> start(String type, Map<String, dynamic> payload) {
    throw UnimplementedError('远程执行将在后续版本提供');
  }

  @override
  Future<void> stop() async {}

  @override
  Future<void> dispose() async {
    await _events.close();
  }
}
