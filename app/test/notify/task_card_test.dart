// The 7-state task card (lib/notify/task_card.dart): one card per
// account+host+session+turn. The pet keeps its own mood; this is a parallel
// source that the Kotlin renderer and remote tracking build on.
//
// Task 1 pins the value type and its wire shape; Task 2 the state mapping;
// Task 3 the sticky target ownership.

import 'package:dsh_app/notify/task_card.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('TaskCard exposes the seven states and a terminal flag', () {
    expect(
      TaskState.values.map((s) => s.name),
      containsAll(['running', 'waitingApproval', 'waitingInput', 'done', 'failed', 'stopped', 'ended']),
    );
    expect(const TaskCard(state: TaskState.done, host: 'h', sessionId: 's').isTerminal, isTrue);
    expect(const TaskCard(state: TaskState.failed, host: 'h', sessionId: 's').isTerminal, isTrue);
    expect(const TaskCard(state: TaskState.stopped, host: 'h', sessionId: 's').isTerminal, isTrue);
    expect(const TaskCard(state: TaskState.ended, host: 'h', sessionId: 's').isTerminal, isTrue);
    expect(const TaskCard(state: TaskState.running, host: 'h', sessionId: 's').isTerminal, isFalse);
    expect(const TaskCard(state: TaskState.waitingInput, host: 'h', sessionId: 's').isTerminal, isFalse);
  });

  test('toMap carries state, identity, copy, the request id and the turn id', () {
    final card = TaskCard(
      state: TaskState.waitingApproval,
      host: 'ssh:myhost',
      sessionId: 'sess-1',
      title: '我的会话',
      chip: '待审批',
      publicText: 'Xagent 有任务在跑',
      eventId: 'evt-9',
      source: 'claude-code',
      turn: 'runRef-7',
    );
    final m = card.toMap();
    expect(m['state'], 'waitingApproval');
    expect(m['host'], 'ssh:myhost');
    expect(m['sessionId'], 'sess-1');
    expect(m['chip'], '待审批');
    expect(m['publicText'], 'Xagent 有任务在跑');
    expect(m['eventId'], 'evt-9');
    expect(m['source'], 'claude-code');
    expect(m['turn'], 'runRef-7');
    expect(m['sinceMs'], isNull);
    expect(m['title'], '我的会话');
  });

  test('a card with a start moment carries sinceMs', () {
    final since = DateTime.fromMillisecondsSinceEpoch(1234);
    final card = TaskCard(state: TaskState.running, host: 'h', sessionId: 's', since: since);
    expect(card.toMap()['sinceMs'], 1234);
  });

  test('equal cards compare equal and hash equal', () {
    const a = TaskCard(state: TaskState.running, host: 'h', sessionId: 's');
    const b = TaskCard(state: TaskState.running, host: 'h', sessionId: 's');
    expect(a, equals(b));
    expect(a.hashCode, b.hashCode);
    expect(a, isNot(equals(TaskCard(state: TaskState.done, host: 'h', sessionId: 's'))));
  });
}
