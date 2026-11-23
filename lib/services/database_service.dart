// lib/services/database_service.dart
//
// Cloud Firestore data layer for RSU Student Portal.
// Top-level collections mirror the old SQLite tables, and every document has
// a `uid` field naming the student it belongs to:
//
//   profiles/{uid}              student profile (doc id = uid)
//   courses/{id}                uid, code, name, instructor, ...
//   assignments/{id}            uid, course_id, name, weight, score, total
//   calendar_events/{id}        uid, title, course_code, time, date, type
//   notifications/{id}          uid, title, body, ..., is_read, created_at
//
// Who may read/write what is enforced server-side by firestore.rules.
// Queries only use equality filters (sorting happens in Dart), so no custom
// Firestore indexes are needed. Firestore also caches data on the device,
// so the app keeps working offline and syncs when it reconnects.

import 'package:cloud_firestore/cloud_firestore.dart';
import '../models/models.dart';

class DatabaseService {
  static final DatabaseService _instance = DatabaseService._internal();
  factory DatabaseService() => _instance;
  DatabaseService._internal();

  final FirebaseFirestore _fs = FirebaseFirestore.instance;

  CollectionReference<Map<String, dynamic>> get _profiles => _fs.collection('profiles');
  CollectionReference<Map<String, dynamic>> get _courses => _fs.collection('courses');
  CollectionReference<Map<String, dynamic>> get _assignments => _fs.collection('assignments');
  CollectionReference<Map<String, dynamic>> get _events => _fs.collection('calendar_events');
  CollectionReference<Map<String, dynamic>> get _notifs => _fs.collection('notifications');

  /// Document IDs are global in Firestore, so new docs get the owner's uid as
  /// a prefix — two students creating a record in the same millisecond can't
  /// collide. IDs that already carry the prefix are left alone.
  static String _ownedId(String uid, String id) =>
      id.startsWith('${uid}_') ? id : '${uid}_$id';

  // ─── Student Profile ──────────────────────────────────────────────────────

  Future<StudentProfile?> getProfile(String uid) async {
    final doc = await _profiles.doc(uid).get();
    if (!doc.exists) return null;
    return _profileFromDoc(doc.id, doc.data()!);
  }

  Future<void> upsertProfile(StudentProfile p) async {
    await _profiles.doc(p.uid).set({
      'uid': p.uid, 'name': p.name, 'email': p.email,
      'student_id': p.studentId, 'major': p.major, 'year': p.year,
      'phone': p.phone, 'address': p.address,
      'enroll_status': p.enrollmentStatus, 'start_date': p.startDate,
      'graduation': p.expectedGraduation, 'gpa': p.gpa,
    });
  }

  Future<void> updateProfileField(String uid, Map<String, dynamic> fields) async {
    // Only these profile fields may be patched by the student themselves.
    const allowed = {'name', 'email', 'phone', 'address', 'gpa'};
    final updates = {
      for (final e in fields.entries)
        if (allowed.contains(e.key)) e.key: e.value,
    };
    if (updates.isNotEmpty) await _profiles.doc(uid).update(updates);
  }

  // ─── Courses ──────────────────────────────────────────────────────────────

  Future<List<Course>> getCourses(String uid) async {
    final courseSnap = await _courses.where('uid', isEqualTo: uid).get();
    final assignSnap = await _assignments.where('uid', isEqualTo: uid).get();

    final byCourse = <String, List<Assignment>>{};
    for (final d in assignSnap.docs) {
      byCourse.putIfAbsent(d.data()['course_id'] as String, () => [])
          .add(_assignmentFromDoc(d.id, d.data()));
    }

    final courses = courseSnap.docs.map((d) => _courseFromDoc(d.id, d.data())).toList()
      ..sort((a, b) => a.code.compareTo(b.code));
    for (final c in courses) {
      c.assignments = (byCourse[c.id] ?? [])..sort((a, b) => a.name.compareTo(b.name));
    }
    return courses;
  }

  Future<void> insertCourse(String uid, Course course) async {
    await _courses.doc(_ownedId(uid, course.id)).set({'uid': uid, ..._courseFields(course)});
  }

  Future<void> updateCourse(String uid, Course course) async {
    await _courses.doc(course.id).update(_courseFields(course));
  }

  Future<void> deleteCourse(String uid, String courseId) async {
    final snap = await _assignments
        .where('uid', isEqualTo: uid)
        .where('course_id', isEqualTo: courseId)
        .get();
    final batch = _fs.batch();
    for (final d in snap.docs) {
      batch.delete(d.reference);
    }
    batch.delete(_courses.doc(courseId));
    await batch.commit();
  }

  // ─── Assignments ──────────────────────────────────────────────────────────

  Future<List<Assignment>> getAssignments(String uid, String courseId) async {
    final snap = await _assignments
        .where('uid', isEqualTo: uid)
        .where('course_id', isEqualTo: courseId)
        .get();
    return snap.docs.map((d) => _assignmentFromDoc(d.id, d.data())).toList()
      ..sort((a, b) => a.name.compareTo(b.name));
  }

  Future<void> insertAssignment(String uid, String courseId, Assignment a) async {
    await _assignments.doc(_ownedId(uid, a.id)).set({
      'uid': uid, 'course_id': courseId,
      'name': a.name, 'weight': a.weight, 'score': a.score, 'total': a.total,
    });
  }

  Future<void> updateAssignment(String uid, String courseId, Assignment a) async {
    await _assignments.doc(a.id).update({
      'name': a.name, 'weight': a.weight, 'score': a.score, 'total': a.total,
    });
  }

  Future<void> deleteAssignment(String uid, String courseId, String assignmentId) async {
    await _assignments.doc(assignmentId).delete();
  }

  // ─── Calendar Events ──────────────────────────────────────────────────────

  Future<List<CalendarEvent>> getCalendarEvents(String uid) async {
    final snap = await _events.where('uid', isEqualTo: uid).get();
    return snap.docs.map((d) => _eventFromDoc(d.id, d.data())).toList()
      ..sort((a, b) => a.date.compareTo(b.date));
  }

  Future<void> insertCalendarEvent(String uid, CalendarEvent e) async {
    await _events.doc(_ownedId(uid, e.id)).set({'uid': uid, ..._eventFields(e)});
  }

  Future<void> updateCalendarEvent(String uid, CalendarEvent e) async {
    await _events.doc(e.id).update(_eventFields(e));
  }

  Future<void> deleteCalendarEvent(String uid, String eventId) async {
    await _events.doc(eventId).delete();
  }

  // ─── Notifications ────────────────────────────────────────────────────────

  Future<List<AppNotification>> getNotifications(String uid) async {
    final snap = await _notifs.where('uid', isEqualTo: uid).get();
    final docs = snap.docs.toList()
      ..sort((a, b) => _millis(b.data()['created_at']).compareTo(_millis(a.data()['created_at'])));
    return docs.map((d) => _notifFromDoc(d.id, d.data())).toList();
  }

  Future<void> insertNotification(String uid, AppNotification n) async {
    await _notifs.doc(_ownedId(uid, n.id)).set({
      'uid': uid, ..._notifFields(n),
      'created_at': FieldValue.serverTimestamp(),
    });
  }

  Future<void> updateNotification(String uid, AppNotification n) async {
    await _notifs.doc(n.id).update(_notifFields(n));
  }

  Future<void> markNotificationRead(String uid, String notifId) async {
    await _notifs.doc(notifId).update({'is_read': true});
  }

  Future<void> markAllNotificationsRead(String uid) async {
    final snap = await _notifs
        .where('uid', isEqualTo: uid)
        .where('is_read', isEqualTo: false)
        .get();
    final batch = _fs.batch();
    for (final d in snap.docs) {
      batch.update(d.reference, {'is_read': true});
    }
    await batch.commit();
  }

  Future<void> deleteNotification(String uid, String notifId) async {
    await _notifs.doc(notifId).delete();
  }

  // ─── Seed Default Data ────────────────────────────────────────────────────

  /// Called on login — gives a new student sample academic data.
  /// IDs are prefixed with the uid so every student gets their own rows.
  Future<void> seedData(String uid, String email) async {
    final existing = await _courses.where('uid', isEqualTo: uid).limit(1).get();
    if (existing.docs.isNotEmpty) return;

    final batch = _fs.batch();

    final profile = await _profiles.doc(uid).get();
    if (!profile.exists) {
      batch.set(_profiles.doc(uid), {
        'uid': uid, 'name': 'Alex Johnson', 'email': email,
        'student_id': 'STU-2024-001', 'major': 'Computer Science',
        'year': 'Junior', 'phone': '+1 (555) 123-4567',
        'address': '123 Campus Drive, Dorm A, Room 204',
        'enroll_status': 'Full-time', 'start_date': 'Fall 2023',
        'graduation': 'Spring 2027', 'gpa': 3.75,
      });
    }

    const courses = [
      {'id': 'cs201', 'code': 'CS 201', 'name': 'Data Structures',
       'instructor': 'Dr. Smith', 'time': '9:00 AM - 10:30 AM',
       'location': 'Tech Building, Room 204', 'days': 'Mon, Wed, Fri',
       'credits': 4, 'color_hex': '#4F8EF7'},
      {'id': 'cs305', 'code': 'CS 305', 'name': 'Database Systems',
       'instructor': 'Prof. Johnson', 'time': '11:00 AM - 12:30 PM',
       'location': 'Science Hall, Room 101', 'days': 'Tue, Thu',
       'credits': 3, 'color_hex': '#22C55E'},
      {'id': 'cs340', 'code': 'CS 340', 'name': 'Web Development',
       'instructor': 'Dr. Williams', 'time': '2:00 PM - 3:30 PM',
       'location': 'Tech Building, Room 305', 'days': 'Mon, Wed',
       'credits': 3, 'color_hex': '#A855F7'},
      {'id': 'cs401', 'code': 'CS 401', 'name': 'Software Engineering',
       'instructor': 'Prof. Brown', 'time': '4:00 PM - 5:30 PM',
       'location': 'Engineering Building, Room 210', 'days': 'Tue, Thu',
       'credits': 4, 'color_hex': '#F97316'},
      {'id': 'cs350', 'code': 'CS 350', 'name': 'Computer Networks',
       'instructor': 'Prof. Lee', 'time': '10:00 AM - 11:30 AM',
       'location': 'Tech Building, Room 150', 'days': 'Mon, Wed, Fri',
       'credits': 3, 'color_hex': '#EF4444'},
    ];
    for (final c in courses) {
      final data = Map<String, dynamic>.of(c)..remove('id');
      batch.set(_courses.doc('${uid}_${c['id']}'), {...data, 'uid': uid});
    }

    const assignments = {
      'cs201': [
        {'id': 'a1', 'name': 'Assignment 1', 'weight': 0.15, 'score': 95, 'total': 100},
        {'id': 'a2', 'name': 'Assignment 2', 'weight': 0.15, 'score': 88, 'total': 100},
        {'id': 'mid', 'name': 'Midterm Exam', 'weight': 0.30, 'score': 90, 'total': 100},
        {'id': 'fin', 'name': 'Final Project', 'weight': 0.40, 'score': 94, 'total': 100},
      ],
      'cs305': [
        {'id': 'l1', 'name': 'Lab 1', 'weight': 0.20, 'score': 88, 'total': 100},
        {'id': 'q1', 'name': 'Quiz 1', 'weight': 0.15, 'score': 85, 'total': 100},
        {'id': 'mid', 'name': 'Midterm', 'weight': 0.30, 'score': 82, 'total': 100},
        {'id': 'fin', 'name': 'Final Exam', 'weight': 0.35, 'score': 78, 'total': 100},
      ],
      'cs340': [
        {'id': 'p1', 'name': 'Project 1', 'weight': 0.25, 'score': 90, 'total': 100},
        {'id': 'p2', 'name': 'Project 2', 'weight': 0.25, 'score': 82, 'total': 100},
        {'id': 'mid', 'name': 'Midterm', 'weight': 0.25, 'score': 79, 'total': 100},
        {'id': 'fin', 'name': 'Final Project', 'weight': 0.25, 'score': 85, 'total': 100},
      ],
      'cs401': [
        {'id': 's1', 'name': 'Sprint 1', 'weight': 0.20, 'score': 88, 'total': 100},
        {'id': 's2', 'name': 'Sprint 2', 'weight': 0.20, 'score': 90, 'total': 100},
        {'id': 'dd', 'name': 'Design Doc', 'weight': 0.30, 'score': 85, 'total': 100},
        {'id': 'fs', 'name': 'Final Sprint', 'weight': 0.30, 'score': 92, 'total': 100},
      ],
      'cs350': [
        {'id': 'l1', 'name': 'Lab 1', 'weight': 0.20, 'score': 80, 'total': 100},
        {'id': 'l2', 'name': 'Lab 2', 'weight': 0.20, 'score': 75, 'total': 100},
        {'id': 'mid', 'name': 'Midterm', 'weight': 0.30, 'score': 72, 'total': 100},
        {'id': 'fin', 'name': 'Final Exam', 'weight': 0.30, 'score': 78, 'total': 100},
      ],
    };
    for (final entry in assignments.entries) {
      final courseId = '${uid}_${entry.key}';
      for (final a in entry.value) {
        final data = Map<String, dynamic>.of(a)..remove('id');
        batch.set(_assignments.doc('${courseId}_${a['id']}'),
            {...data, 'uid': uid, 'course_id': courseId});
      }
    }

    final now = DateTime.now();
    DateTime inDays(int d) => DateTime(now.year, now.month, now.day + d);
    final events = [
      {'id': 'ev1', 'title': 'Data Structures Midterm', 'course_code': 'CS 201',
       'time': '9:00 AM', 'date': inDays(4), 'type': 'exam'},
      {'id': 'ev2', 'title': 'Web Development Project Due', 'course_code': 'CS 340',
       'time': '11:59 PM', 'date': inDays(6), 'type': 'assignment'},
      {'id': 'ev3', 'title': 'Spring Career Fair', 'course_code': '',
       'time': '10:00 AM', 'date': inDays(8), 'type': 'event'},
      {'id': 'ev4', 'title': 'DB Systems Quiz', 'course_code': 'CS 305',
       'time': '11:00 AM', 'date': inDays(3), 'type': 'exam'},
      {'id': 'ev5', 'title': 'Software Eng. Sprint Due', 'course_code': 'CS 401',
       'time': '5:30 PM', 'date': inDays(10), 'type': 'assignment'},
    ];
    for (final e in events) {
      final data = Map<String, dynamic>.of(e)..remove('id');
      data['date'] = Timestamp.fromDate(e['date'] as DateTime);
      batch.set(_events.doc('${uid}_${e['id']}'), {...data, 'uid': uid});
    }

    const notifs = [
      {'id': 'n1', 'title': 'Grade Posted',
       'body': 'Your grade for CS 201 Assignment 2 has been posted: 88/100',
       'time_ago': '2 hours ago', 'type': 'grade', 'action_label': 'Grades', 'is_read': false},
      {'id': 'n2', 'title': 'Upcoming Deadline',
       'body': "Web Development Project is due in 3 days. Don't forget to submit!",
       'time_ago': '5 hours ago', 'type': 'deadline', 'action_label': 'Assignments', 'is_read': false},
      {'id': 'n3', 'title': 'Class Cancelled',
       'body': 'CS 350 class has been cancelled. Check calendar for makeup date.',
       'time_ago': '1 day ago', 'type': 'cancelled', 'action_label': 'Schedule', 'is_read': false},
      {'id': 'n4', 'title': 'Registration Reminder',
       'body': 'Fall 2026 course registration opens on April 20.',
       'time_ago': '1 day ago', 'type': 'info', 'action_label': 'Registration', 'is_read': true},
      {'id': 'n5', 'title': 'New Announcement',
       'body': 'Prof. Johnson posted a new announcement in CS 305.',
       'time_ago': '2 days ago', 'type': 'info', 'action_label': 'Courses', 'is_read': true},
    ];
    for (final n in notifs) {
      final data = Map<String, dynamic>.of(n)..remove('id');
      batch.set(_notifs.doc('${uid}_${n['id']}'),
          {...data, 'uid': uid, 'created_at': FieldValue.serverTimestamp()});
    }

    await batch.commit();
  }

  // ─── Professor Queries ────────────────────────────────────────────────────
  // Courses are stored per student, so a professor's "course" is every
  // student's course document with the same code taught by that instructor.

  Future<List<TaughtCourse>> getTaughtCourses(String instructor) async {
    final snap = await _courses.where('instructor', isEqualTo: instructor).get();

    final byCode = <String, List<CourseEnrollment>>{};
    final profileCache = <String, StudentProfile?>{};
    for (final d in snap.docs) {
      final uid = d.data()['uid'] as String;
      final course = _courseFromDoc(d.id, d.data());
      course.assignments = await getAssignments(uid, course.id);
      final profile = profileCache.containsKey(uid)
          ? profileCache[uid]
          : (profileCache[uid] = await getProfile(uid));
      byCode.putIfAbsent(course.code, () => []).add(CourseEnrollment(
        uid: uid,
        studentName: profile?.name ?? 'Unknown student',
        studentId: profile?.studentId ?? '',
        course: course,
      ));
    }

    final codes = byCode.keys.toList()..sort();
    return [
      for (final code in codes)
        () {
          final students = byCode[code]!..sort((a, b) => a.studentName.compareTo(b.studentName));
          final first = students.first.course;
          return TaughtCourse(
            code: first.code, name: first.name, time: first.time,
            location: first.location, days: first.days,
            colorHex: first.colorHex, students: students,
          );
        }(),
    ];
  }

  // ─── Field Mappers ────────────────────────────────────────────────────────

  Map<String, dynamic> _courseFields(Course c) => {
        'code': c.code, 'name': c.name, 'instructor': c.instructor,
        'time': c.time, 'location': c.location, 'days': c.days,
        'credits': c.credits, 'color_hex': c.colorHex,
      };

  Map<String, dynamic> _eventFields(CalendarEvent e) => {
        'title': e.title, 'course_code': e.courseCode, 'time': e.time,
        'date': Timestamp.fromDate(e.date), 'type': e.type.name,
      };

  Map<String, dynamic> _notifFields(AppNotification n) => {
        'title': n.title, 'body': n.body, 'time_ago': n.timeAgo,
        'type': n.type.name, 'action_label': n.actionLabel, 'is_read': n.isRead,
      };

  StudentProfile _profileFromDoc(String id, Map<String, dynamic> r) => StudentProfile(
        uid: id, name: r['name'] ?? '', email: r['email'] ?? '',
        studentId: r['student_id'] ?? '', major: r['major'] ?? '',
        year: r['year'] ?? '', phone: r['phone'] ?? '',
        address: r['address'] ?? '', enrollmentStatus: r['enroll_status'] ?? '',
        startDate: r['start_date'] ?? '', expectedGraduation: r['graduation'] ?? '',
        gpa: (r['gpa'] as num? ?? 0).toDouble(),
      );

  Course _courseFromDoc(String id, Map<String, dynamic> r) => Course(
        id: id, code: r['code'] ?? '', name: r['name'] ?? '',
        instructor: r['instructor'] ?? '', time: r['time'] ?? '',
        location: r['location'] ?? '', days: r['days'] ?? '',
        credits: (r['credits'] as num? ?? 3).toInt(),
        colorHex: r['color_hex'] ?? '#4F8EF7',
      );

  Assignment _assignmentFromDoc(String id, Map<String, dynamic> r) => Assignment(
        id: id, name: r['name'] ?? '',
        weight: (r['weight'] as num? ?? 0).toDouble(),
        score: (r['score'] as num? ?? 0).toInt(),
        total: (r['total'] as num? ?? 100).toInt(),
      );

  CalendarEvent _eventFromDoc(String id, Map<String, dynamic> r) => CalendarEvent(
        id: id, title: r['title'] ?? '',
        courseCode: r['course_code'] ?? '', time: r['time'] ?? '',
        date: _toDate(r['date']),
        type: EventType.values.asNameMap()[r['type']] ?? EventType.event,
      );

  AppNotification _notifFromDoc(String id, Map<String, dynamic> r) => AppNotification(
        id: id, title: r['title'] ?? '', body: r['body'] ?? '',
        timeAgo: r['time_ago'] ?? '',
        type: NotificationType.values.asNameMap()[r['type']] ?? NotificationType.info,
        actionLabel: r['action_label'] ?? '',
        isRead: r['is_read'] == true,
      );

  // Dates may be Timestamps (normal) or ints (if typed by hand in the console).
  static DateTime _toDate(dynamic v) {
    if (v is Timestamp) return v.toDate();
    if (v is num) return DateTime.fromMillisecondsSinceEpoch(v.toInt());
    return DateTime.now();
  }

  // A just-written serverTimestamp reads back as null locally until synced;
  // treat it as "now" so new notifications sort to the top.
  static int _millis(dynamic v) {
    if (v is Timestamp) return v.millisecondsSinceEpoch;
    if (v is num) return v.toInt();
    return DateTime.now().millisecondsSinceEpoch;
  }
}
