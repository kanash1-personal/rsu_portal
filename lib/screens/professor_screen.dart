// lib/screens/professor_screen.dart
// Professor portal — shown instead of MainNav for accounts listed in
// AppProvider._professors. Lists the courses the professor teaches, the
// students enrolled in each, and lets them grade, add assessments and
// post announcements (which land in the students' Alerts tab).

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../models/models.dart';
import '../providers/app_provider.dart';
import '../theme.dart';

// ─── Home: course list ────────────────────────────────────────────────────

class ProfessorHomeScreen extends StatefulWidget {
  const ProfessorHomeScreen({super.key});

  @override
  State<ProfessorHomeScreen> createState() => _ProfessorHomeScreenState();
}

class _ProfessorHomeScreenState extends State<ProfessorHomeScreen> {
  late Future<List<TaughtCourse>> _future;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  void _reload() {
    _future = context.read<AppProvider>().loadTaughtCourses();
  }

  Future<void> _refresh() async {
    setState(_reload);
    await _future;
  }

  @override
  Widget build(BuildContext context) {
    final p = context.watch<AppProvider>();
    return Scaffold(
      appBar: AppBar(
        title: const Text('Professor Portal'),
        actions: [
          IconButton(
            tooltip: 'Sign out',
            icon: const Icon(Icons.logout),
            onPressed: () => p.signOut(),
          ),
        ],
      ),
      body: FutureBuilder<List<TaughtCourse>>(
        future: _future,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snap.hasError) {
            return Center(child: Text('Could not load courses: ${snap.error}'));
          }
          final courses = snap.data ?? [];
          final studentCount = courses
              .expand((c) => c.students.map((s) => s.uid))
              .toSet()
              .length;
          return RefreshIndicator(
            onRefresh: _refresh,
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                _header(p, courses.length, studentCount),
                const SizedBox(height: 20),
                const Text('My Courses',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: AppTheme.textPrimary)),
                const SizedBox(height: 10),
                if (courses.isEmpty)
                  AppCard(
                    child: Text(
                      'No courses found for ${p.professorName}.\n\n'
                      "Courses appear here once a student whose schedule includes a "
                      '${p.professorName} class has signed in on this device.',
                      style: const TextStyle(color: AppTheme.textSecondary, fontSize: 13),
                    ),
                  ),
                for (final c in courses) ...[
                  _courseCard(c),
                  const SizedBox(height: 10),
                ],
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _header(AppProvider p, int courseCount, int studentCount) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: AppTheme.primary,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            const CircleAvatar(
              radius: 24, backgroundColor: Colors.white24,
              child: Icon(Icons.person, color: Colors.white),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(p.professorName ?? 'Professor',
                    style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w700)),
                Text(p.user?.email ?? '',
                    style: const TextStyle(color: Colors.white70, fontSize: 13)),
              ]),
            ),
          ]),
          const SizedBox(height: 16),
          Row(children: [
            _stat('$courseCount', 'Courses'),
            const SizedBox(width: 24),
            _stat('$studentCount', 'Students'),
          ]),
        ],
      ),
    );
  }

  Widget _stat(String value, String label) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(value, style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w800)),
          Text(label, style: const TextStyle(color: Colors.white70, fontSize: 12)),
        ],
      );

  Widget _courseCard(TaughtCourse c) {
    return AppCard(
      onTap: () async {
        await Navigator.push(context,
            MaterialPageRoute(builder: (_) => ProfessorCourseScreen(code: c.code)));
        if (mounted) setState(_reload);
      },
      child: Row(children: [
        Container(
          width: 6, height: 56,
          decoration: BoxDecoration(color: courseColor(c.colorHex), borderRadius: BorderRadius.circular(3)),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${c.code} · ${c.name}',
                style: const TextStyle(fontWeight: FontWeight.w700, color: AppTheme.textPrimary)),
            const SizedBox(height: 2),
            Text('${c.days} · ${c.time}',
                style: const TextStyle(fontSize: 12, color: AppTheme.textSecondary)),
            Text(c.location, style: const TextStyle(fontSize: 12, color: AppTheme.textSecondary)),
          ]),
        ),
        Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Text('${c.students.length}',
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: AppTheme.textPrimary)),
          Text(c.students.length == 1 ? 'student' : 'students',
              style: const TextStyle(fontSize: 11, color: AppTheme.textMuted)),
          const SizedBox(height: 4),
          Text('avg ${(c.classAverage * 100).toStringAsFixed(0)}%',
              style: const TextStyle(fontSize: 12, color: AppTheme.primary, fontWeight: FontWeight.w600)),
        ]),
      ]),
    );
  }
}

// ─── Course detail: roster + actions ──────────────────────────────────────

class ProfessorCourseScreen extends StatefulWidget {
  final String code;
  const ProfessorCourseScreen({super.key, required this.code});

  @override
  State<ProfessorCourseScreen> createState() => _ProfessorCourseScreenState();
}

class _ProfessorCourseScreenState extends State<ProfessorCourseScreen> {
  TaughtCourse? _course;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final all = await context.read<AppProvider>().loadTaughtCourses();
    if (!mounted) return;
    setState(() {
      _course = all.where((c) => c.code == widget.code).firstOrNull;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = _course;
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.code),
        actions: [
          if (c != null) ...[
            IconButton(
              tooltip: 'Post announcement',
              icon: const Icon(Icons.campaign_outlined),
              onPressed: () => _announce(c),
            ),
            IconButton(
              tooltip: 'Add assessment',
              icon: const Icon(Icons.post_add),
              onPressed: () => _addAssessment(c),
            ),
          ],
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : c == null
              ? const Center(child: Text('This course has no enrolled students.'))
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      AppCard(
                        child: Row(children: [
                          Expanded(
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Text(c.name,
                                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                              const SizedBox(height: 4),
                              Text('${c.days} · ${c.time}\n${c.location}',
                                  style: const TextStyle(fontSize: 12, color: AppTheme.textSecondary)),
                            ]),
                          ),
                          Column(children: [
                            Text('${(c.classAverage * 100).toStringAsFixed(0)}%',
                                style: const TextStyle(
                                    fontSize: 22, fontWeight: FontWeight.w800, color: AppTheme.primary)),
                            const Text('class avg',
                                style: TextStyle(fontSize: 11, color: AppTheme.textMuted)),
                          ]),
                        ]),
                      ),
                      const SizedBox(height: 20),
                      Text('Students (${c.students.length})',
                          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                      const SizedBox(height: 10),
                      for (final s in c.students) ...[
                        _studentTile(s),
                        const SizedBox(height: 8),
                      ],
                    ],
                  ),
                ),
    );
  }

  Widget _studentTile(CourseEnrollment s) {
    final p = context.read<AppProvider>();
    final score = s.course.weightedScore;
    return AppCard(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      onTap: () async {
        await Navigator.push(context, MaterialPageRoute(
            builder: (_) => ProfessorStudentGradesScreen(enrollment: s)));
        if (mounted) _load();
      },
      child: Row(children: [
        CircleAvatar(
          backgroundColor: AppTheme.primaryLight,
          child: Text(s.studentName.isNotEmpty ? s.studentName[0] : '?',
              style: const TextStyle(color: AppTheme.primary, fontWeight: FontWeight.w700)),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(s.studentName, style: const TextStyle(fontWeight: FontWeight.w600)),
            Text(s.studentId, style: const TextStyle(fontSize: 12, color: AppTheme.textSecondary)),
          ]),
        ),
        Text(p.gradeFromScore(score),
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: AppTheme.textPrimary)),
        const SizedBox(width: 8),
        Text('${(score * 100).toStringAsFixed(0)}%',
            style: const TextStyle(color: AppTheme.textSecondary)),
        const Icon(Icons.chevron_right, color: AppTheme.textMuted),
      ]),
    );
  }

  Future<void> _announce(TaughtCourse c) async {
    final titleCtrl = TextEditingController();
    final bodyCtrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Post Announcement'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: titleCtrl, decoration: const InputDecoration(labelText: 'Title')),
          TextField(
            controller: bodyCtrl, maxLines: 3,
            decoration: const InputDecoration(labelText: 'Message'),
          ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Send')),
        ],
      ),
    );
    if (ok != true || titleCtrl.text.trim().isEmpty || bodyCtrl.text.trim().isEmpty) return;
    if (!mounted) return;
    await context.read<AppProvider>().postAnnouncement(c, titleCtrl.text.trim(), bodyCtrl.text.trim());
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Announcement sent to ${c.students.length} student(s).')),
    );
  }

  Future<void> _addAssessment(TaughtCourse c) async {
    final nameCtrl = TextEditingController();
    final weightCtrl = TextEditingController();
    final totalCtrl = TextEditingController(text: '100');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Add Assessment'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: 'Name (e.g. Quiz 2)')),
          TextField(
            controller: weightCtrl, keyboardType: TextInputType.number,
            decoration: const InputDecoration(labelText: 'Weight (%)'),
          ),
          TextField(
            controller: totalCtrl, keyboardType: TextInputType.number,
            decoration: const InputDecoration(labelText: 'Total points'),
          ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Add')),
        ],
      ),
    );
    final name = nameCtrl.text.trim();
    final weight = double.tryParse(weightCtrl.text.trim());
    final total = int.tryParse(totalCtrl.text.trim());
    if (ok != true || name.isEmpty || weight == null || total == null || total <= 0) return;
    if (!mounted) return;
    await context.read<AppProvider>().addAssessment(c, name, weight / 100, total);
    await _load();
  }
}

// ─── One student's grades in one course ───────────────────────────────────

class ProfessorStudentGradesScreen extends StatefulWidget {
  final CourseEnrollment enrollment;
  const ProfessorStudentGradesScreen({super.key, required this.enrollment});

  @override
  State<ProfessorStudentGradesScreen> createState() => _ProfessorStudentGradesScreenState();
}

class _ProfessorStudentGradesScreenState extends State<ProfessorStudentGradesScreen> {
  late List<Assignment> _assignments = List.of(widget.enrollment.course.assignments);

  @override
  Widget build(BuildContext context) {
    final e = widget.enrollment;
    final weighted = _assignments.fold(0.0, (s, a) => s + a.percentage * a.weight);
    final p = context.read<AppProvider>();
    return Scaffold(
      appBar: AppBar(title: Text(e.studentName)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          AppCard(
            child: Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${e.course.code} · ${e.course.name}',
                      style: const TextStyle(fontWeight: FontWeight.w700)),
                  Text(e.studentId, style: const TextStyle(fontSize: 12, color: AppTheme.textSecondary)),
                ]),
              ),
              Text('${p.gradeFromScore(weighted)}  ${(weighted * 100).toStringAsFixed(0)}%',
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: AppTheme.primary)),
            ]),
          ),
          const SizedBox(height: 16),
          const Text('Tap an assessment to edit the score',
              style: TextStyle(fontSize: 12, color: AppTheme.textMuted)),
          const SizedBox(height: 8),
          if (_assignments.isEmpty)
            const AppCard(child: Text('No assessments yet.')),
          for (final a in _assignments) ...[
            AppCard(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              onTap: () => _editScore(a),
              child: Row(children: [
                Expanded(
                  child: Text('${a.name} (${(a.weight * 100).toStringAsFixed(0)}%)',
                      style: const TextStyle(fontWeight: FontWeight.w600)),
                ),
                Text('${a.score}/${a.total}', style: const TextStyle(color: AppTheme.textSecondary)),
                const SizedBox(width: 6),
                const Icon(Icons.edit_outlined, size: 18, color: AppTheme.textMuted),
              ]),
            ),
            const SizedBox(height: 8),
          ],
        ],
      ),
    );
  }

  Future<void> _editScore(Assignment a) async {
    final ctrl = TextEditingController(text: '${a.score}');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(a.name),
        content: TextField(
          controller: ctrl, autofocus: true, keyboardType: TextInputType.number,
          decoration: InputDecoration(labelText: 'Score', suffixText: '/ ${a.total}'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Save')),
        ],
      ),
    );
    final score = int.tryParse(ctrl.text.trim());
    if (ok != true || score == null || score < 0 || score > a.total) return;
    final updated = Assignment(id: a.id, name: a.name, weight: a.weight, score: score, total: a.total);
    if (!mounted) return;
    await context.read<AppProvider>().gradeAssignment(widget.enrollment, updated);
    if (!mounted) return;
    setState(() {
      _assignments = [for (final x in _assignments) x.id == a.id ? updated : x];
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Saved. ${widget.enrollment.studentName} has been notified.')),
    );
  }
}
