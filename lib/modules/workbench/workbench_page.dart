import 'package:flutter/cupertino.dart';
import 'package:get/get.dart';

import 'package:fuckzju/model/period.dart';
import 'package:fuckzju/model/scholar.dart';
import 'package:fuckzju/model/task.dart';
import 'package:fuckzju/modules/account/account_page.dart';
import 'package:fuckzju/modules/course/zhs_controller.dart';
import 'package:fuckzju/modules/course/zhs_page.dart';
import 'package:fuckzju/modules/elang/elang_controller.dart';
import 'package:fuckzju/modules/elang/elang_page.dart';
import 'package:fuckzju/modules/run/run_controller.dart';
import 'package:fuckzju/modules/run/run_page.dart';
import 'package:fuckzju/modules/seat/seat_controller.dart';
import 'package:fuckzju/modules/seat/seat_page.dart';
import 'package:fuckzju/modules/selection/selection_controller.dart';
import 'package:fuckzju/modules/selection/selection_page.dart';
import 'package:fuckzju/page/flow/flow_view.dart';

class WorkbenchPage extends StatelessWidget {
  const WorkbenchPage({super.key});

  static String _two(int n) => n.toString().padLeft(2, '0');

  static String _hm(DateTime d) => '${_two(d.hour)}:${_two(d.minute)}';

  static String _mdhm(DateTime d) =>
      '${_two(d.month)}-${_two(d.day)} ${_hm(d)}';

  static bool _sameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  static String _remaining(DateTime end) {
    final diff = end.difference(DateTime.now());
    if (diff.isNegative) return '已过期';
    if (diff.inDays > 0) {
      return '${diff.inDays}天${diff.inHours % 24}小时后截止';
    }
    if (diff.inHours > 0) return '${diff.inHours}小时后截止';
    return '${diff.inMinutes.clamp(1, 59)}分钟后截止';
  }

  static String _runStatus(RunController run) {
    if (run.submitting) return run.finished ? '提交完成' : '提交中…';
    final scheduled = run.autoSchedule;
    if (scheduled != null) {
      return '定时 ${_hm(scheduled.submitAt.toLocal())} 自动提交';
    }
    if (run.isLoggedIn) {
      if (run.alreadyRuns != null) return '已跑 ${run.alreadyRuns} 次';
      return '已登录';
    }
    return '未登录';
  }

  void _push(BuildContext context, Widget page) {
    Navigator.of(context).push(CupertinoPageRoute<void>(builder: (_) => page));
  }

  @override
  Widget build(BuildContext context) {
    final scholar = Get.find<Rx<Scholar>>(tag: 'scholar');
    final taskList = Get.find<RxList<Task>>(tag: 'taskList');
    final seat = SeatController.instance;
    final zhs = ZhsController.instance;
    final run = RunController.instance;
    final selection = SelectionController.instance;
    final elang = ElangController.instance;

    return CupertinoPageScaffold(
      backgroundColor: CupertinoColors.systemGroupedBackground,
      child: SafeArea(
        bottom: false,
        child: CustomScrollView(
          slivers: [
            const CupertinoSliverNavigationBar(
              largeTitle: Text('工作台'),
              stretch: true,
              border: null,
            ),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _buildModuleGrid(context, seat, zhs, run, selection, elang),
                    const SizedBox(height: 20),
                    Obx(() {
                      final now = DateTime.now();
                      final periods = scholar.value.periods
                          .where((p) =>
                              p.type == PeriodType.classes &&
                              _sameDay(p.startTime, now))
                          .toList()
                        ..sort(comparePeriod);
                      return _buildTodaySchedule(context, periods);
                    }),
                    const SizedBox(height: 20),
                    Obx(() {
                      final now = DateTime.now();
                      final dlls = taskList
                          .where((t) =>
                              t.type == TaskType.deadline &&
                              (t.status == TaskStatus.running ||
                                  t.status == TaskStatus.suspended) &&
                              t.endTime.isAfter(now))
                          .toList()
                        ..sort((a, b) => a.endTime.compareTo(b.endTime));
                      return _buildDdl(context, dlls);
                    }),
                    const SizedBox(height: 20),
                    _buildStatusSection(context, seat, zhs, run, elang),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildModuleGrid(BuildContext context, SeatController seat,
      ZhsController zhs, RunController run, SelectionController selection,
      ElangController elang) {
    return ListenableBuilder(
      listenable: Listenable.merge([seat, zhs, run, selection, elang]),
      builder: (context, _) {
        final seatResult = seat.lastResult ?? '';
        final seatStatus = seat.running
            ? '抢座中…'
            : (seatResult.isNotEmpty ? seatResult : '未运行');
        final progress = zhs.progressLabel ?? '';
        final zhsStatus = zhs.running
            ? (progress.isNotEmpty ? progress : '刷课中…')
            : (zhs.isLoggedIn ? '已登录' : '未登录');
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Padding(
              padding: EdgeInsets.only(left: 4, bottom: 8),
              child: Text(
                '功能入口',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
              ),
            ),
            _SelectionCard(
              selectedCount: selection.selected.length,
              queriedCount: selection.queriedCandidateCount,
              poolCount: selection.candidatePool.length,
              onTap: () => _push(context, const SelectionPage()),
            ),
            const SizedBox(height: 12),
            _WideModuleCard(
              icon: CupertinoIcons.globe,
              color: CupertinoColors.systemPurple,
              title: '慧学外语 elang',
              subtitle: elang.running
                  ? (elang.progressLabel ?? '运行中…')
                  : (elang.loggingIn
                      ? '登录中…'
                      : (elang.isLoggedIn ? '已登录 · 阅读自动练习' : '未登录')),
              onTap: () => _push(context, const ElangPage()),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: _ModuleCard(
                    icon: CupertinoIcons.bookmark_fill,
                    color: CupertinoColors.systemIndigo,
                    title: '图书馆抢座',
                    subtitle: seatStatus,
                    onTap: () => _push(context, const SeatPage()),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _ModuleCard(
                    icon: CupertinoIcons.play_circle_fill,
                    color: CupertinoColors.systemGreen,
                    title: '智慧树刷课',
                    subtitle: zhsStatus,
                    onTap: () => _push(context, const ZhsPage()),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: _ModuleCard(
                    icon: CupertinoIcons.location,
                    color: CupertinoColors.systemOrange,
                    title: '校园跑',
                    subtitle: _runStatus(run),
                    onTap: () => _push(context, const RunPage()),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _ModuleCard(
                    icon: CupertinoIcons.person_crop_circle_fill,
                    color: CupertinoColors.systemBlue,
                    title: '账号中心',
                    subtitle: '统一身份认证',
                    onTap: () => _push(context, const AccountPage()),
                  ),
                ),
              ],
            ),
          ],
        );
      },
    );
  }

  Widget _buildTodaySchedule(BuildContext context, List<Period> periods) {
    return _SectionCard(
      title: '今日课程',
      trailing: GestureDetector(
        onTap: () => _push(context, FlowPage()),
        child: const Text(
          '完整课表',
          style: TextStyle(fontSize: 13, color: CupertinoColors.activeBlue),
        ),
      ),
      child: periods.isEmpty
          ? const _EmptyHint('今日没有课程安排')
          : Column(
              children: [
                for (final p in periods)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(
                          width: 92,
                          child: Text(
                            '${_hm(p.startTime)} - ${_hm(p.endTime)}',
                            style: const TextStyle(
                              fontSize: 13,
                              fontFeatures: [FontFeature.tabularFigures()],
                              color: CupertinoColors.secondaryLabel,
                            ),
                          ),
                        ),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                p.summary,
                                style: const TextStyle(
                                    fontSize: 14, fontWeight: FontWeight.w500),
                              ),
                              if (p.location.isNotEmpty)
                                Text(
                                  p.location,
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: CupertinoColors.secondaryLabel,
                                  ),
                                ),
                            ],
                          ),
                        ),
                        if (p.isRunning)
                          Container(
                            margin: const EdgeInsets.only(left: 6, top: 2),
                            padding: const EdgeInsets.symmetric(
                                horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: CupertinoColors.activeBlue
                                  .resolveFrom(context)
                                  .withValues(alpha: 0.15),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: const Text(
                              '进行中',
                              style: TextStyle(
                                fontSize: 11,
                                color: CupertinoColors.activeBlue,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
              ],
            ),
    );
  }

  Widget _buildDdl(BuildContext context, List<Task> dlls) {
    final shown = dlls.take(4).toList();
    return _SectionCard(
      title: '近期 DDL',
      trailing: dlls.isNotEmpty
          ? Text(
              '共 ${dlls.length} 项',
              style: const TextStyle(
                  fontSize: 13, color: CupertinoColors.secondaryLabel),
            )
          : null,
      child: shown.isEmpty
          ? const _EmptyHint('暂无进行中的 DDL')
          : Column(
              children: [
                for (final t in shown)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          margin: const EdgeInsets.only(top: 5, right: 8),
                          width: 8,
                          height: 8,
                          decoration: const BoxDecoration(
                            color: CupertinoColors.systemRed,
                            shape: BoxShape.circle,
                          ),
                        ),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                t.summary,
                                style: const TextStyle(
                                    fontSize: 14, fontWeight: FontWeight.w500),
                              ),
                              Text(
                                '${_mdhm(t.endTime)} · ${_remaining(t.endTime)}',
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: CupertinoColors.secondaryLabel,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (t.status == TaskStatus.suspended)
                          const Padding(
                            padding: EdgeInsets.only(left: 6),
                            child: Text(
                              '已暂停',
                              style: TextStyle(
                                fontSize: 12,
                                color: CupertinoColors.systemOrange,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
              ],
            ),
    );
  }

  Widget _buildStatusSection(BuildContext context, SeatController seat,
      ZhsController zhs, RunController run, ElangController elang) {
    return ListenableBuilder(
      listenable: Listenable.merge([seat, zhs, run, elang]),
      builder: (context, _) {
        return _SectionCard(
          title: '任务状态',
          child: Column(
            children: [
              _StatusRow(
                label: '图书馆抢座',
                value: seat.running
                    ? '运行中'
                    : ((seat.lastResult ?? '').isNotEmpty
                        ? seat.lastResult!
                        : '空闲'),
                running: seat.running,
                onTap: () => _push(context, const SeatPage()),
              ),
              const _DividerLine(),
              _StatusRow(
                label: '智慧树刷课',
                value: zhs.running
                    ? '${zhs.statusText}${(zhs.progressLabel ?? '').isNotEmpty ? ' · ${zhs.progressLabel}' : ''}'
                    : zhs.statusText,
                running: zhs.running,
                onTap: () => _push(context, const ZhsPage()),
              ),
              const _DividerLine(),
              _StatusRow(
                label: '校园跑',
                value: _runStatus(run),
                running: run.submitting || run.autoSchedule != null,
                onTap: () => _push(context, const RunPage()),
              ),
              const _DividerLine(),
              _StatusRow(
                label: '慧学外语 elang',
                value: elang.running
                    ? (elang.progressLabel ?? '运行中…')
                    : elang.statusText,
                running: elang.running || elang.loggingIn,
                onTap: () => _push(context, const ElangPage()),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _SelectionCard extends StatelessWidget {
  const _SelectionCard({
    required this.selectedCount,
    required this.queriedCount,
    required this.poolCount,
    required this.onTap,
  });

  final int selectedCount;
  final int queriedCount;
  final int poolCount;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final subtitle = selectedCount == 0
        ? '拉取课表 · 冲突求解与教师评价'
        : '已选 $selectedCount 条 · 候选已查询 $queriedCount/$poolCount';
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: CupertinoColors.secondarySystemBackground.resolveFrom(context),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: CupertinoColors.systemTeal
                    .resolveFrom(context)
                    .withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(11),
              ),
              child: const Icon(CupertinoIcons.book_fill,
                  size: 22, color: CupertinoColors.systemTeal),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    '选课助手',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12,
                      color: CupertinoColors.secondaryLabel,
                    ),
                  ),
                ],
              ),
            ),
            const Icon(
              CupertinoIcons.chevron_right,
              size: 16,
              color: CupertinoColors.tertiaryLabel,
            ),
          ],
        ),
      ),
    );
  }
}

class _WideModuleCard extends StatelessWidget {
  const _WideModuleCard({
    required this.icon,
    required this.color,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final Color color;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: CupertinoColors.secondarySystemBackground.resolveFrom(context),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(11),
              ),
              child: Icon(icon, size: 22, color: color),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                        fontSize: 15, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12,
                      color: CupertinoColors.secondaryLabel,
                    ),
                  ),
                ],
              ),
            ),
            const Icon(
              CupertinoIcons.chevron_right,
              size: 16,
              color: CupertinoColors.tertiaryLabel,
            ),
          ],
        ),
      ),
    );
  }
}

class _ModuleCard extends StatelessWidget {
  const _ModuleCard({
    required this.icon,
    required this.color,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final Color color;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: CupertinoColors.secondarySystemBackground.resolveFrom(context),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(icon, size: 20, color: color),
            ),
            const SizedBox(height: 10),
            Text(
              title,
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 2),
            Text(
              subtitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 12,
                color: CupertinoColors.secondaryLabel,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SectionCard extends StatelessWidget {
  const _SectionCard({
    required this.title,
    required this.child,
    this.trailing,
  });

  final String title;
  final Widget child;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
        color: CupertinoColors.secondarySystemBackground.resolveFrom(context),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                      fontSize: 15, fontWeight: FontWeight.w600),
                ),
              ),
              if (trailing != null) trailing!,
            ],
          ),
          const SizedBox(height: 8),
          child,
        ],
      ),
    );
  }
}

class _StatusRow extends StatelessWidget {
  const _StatusRow({
    required this.label,
    required this.value,
    required this.running,
    required this.onTap,
  });

  final String label;
  final String value;
  final bool running;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Row(
          children: [
            Container(
              width: 8,
              height: 8,
              margin: const EdgeInsets.only(right: 8),
              decoration: BoxDecoration(
                color: running
                    ? CupertinoColors.systemGreen
                    : CupertinoColors.systemGrey3,
                shape: BoxShape.circle,
              ),
            ),
            Text(label, style: const TextStyle(fontSize: 14)),
            const Spacer(),
            Flexible(
              child: Text(
                value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.right,
                style: const TextStyle(
                  fontSize: 13,
                  color: CupertinoColors.secondaryLabel,
                ),
              ),
            ),
            const Padding(
              padding: EdgeInsets.only(left: 4),
              child: Icon(
                CupertinoIcons.chevron_right,
                size: 14,
                color: CupertinoColors.tertiaryLabel,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _EmptyHint extends StatelessWidget {
  const _EmptyHint(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Text(
        text,
        style: const TextStyle(
          fontSize: 13,
          color: CupertinoColors.secondaryLabel,
        ),
      ),
    );
  }
}

class _DividerLine extends StatelessWidget {
  const _DividerLine();

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 0.5,
      color: CupertinoColors.separator.resolveFrom(context),
    );
  }
}
