// lib/providers/app_provider.dart
// Auth via Firebase. All data (courses, grades, events, notifications) via Cloud Firestore.

import 'dart:async';
import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import '../models/models.dart';
import '../services/firebase_service.dart';
import '../services/database_service.dart';

class AppProvider extends ChangeNotifier {
  final FirebaseService _auth = FirebaseService();
  final DatabaseService _db = DatabaseService();

  // ─── Auth ─────────────────────────────────────────────────────────────────
  User? _user;
  User? get user => _user;
  bool get isLoggedIn => _user != null;

  // Accounts allowed into the Admin panel (Profile → Quick Actions, or the
  // "Sign in as Admin" checkbox on the login screen).
  // Edit this list to grant/revoke admin access.
  static const List<String> _adminEmails = ['admin@email.com'];

  // Professor accounts → the instructor name used on their courses
  // (must match the `instructor` column, e.g. 'Dr. Smith' teaches CS 201).
  // Professors get their own portal (ProfessorHomeScreen) instead of MainNav.
  static const Map<String, String> _professors = {
    'prof@email.com': 'Dr. Smith',
  };

  String get _email => (_user?.email ?? '').toLowerCase();
  bool get isAdmin => _adminEmails.contains(_email);
  bool get isProfessor => _professors.containsKey(_email);
  String? get professorName => _professors[_email];

  // One-shot flag set by LoginScreen when "Sign in as Admin" is checked;
  // consumed by MainNav right after login to jump straight to AdminScreen.
  bool _pendingAdminEntry = false;
  bool get pendingAdminEntry => _pendingAdminEntry;
  void requestAdminEntry() => _pendingAdminEntry = true;
  void clearPendingAdminEntry() => _pendingAdminEntry = false;

  // ─── Data (from Firestore) ────────────────────────────────────────────────
  StudentProfile? _profile;
  List<Course> _courses = [];
  List<CalendarEvent> _events = [];
  List<AppNotification> _notifications = [];

  StudentProfile? get profile => _profile;
  List<Course> get courses => _courses;
  List<CalendarEvent> get events => _events;
  List<AppNotification> get notifications => _notifications;

  // ─── Loading / error ──────────────────────────────────────────────────────
  bool _loading = false;
  String? _error;
  bool get loading => _loading;
  String? get error => _error;

  // ─── Derived getters ─────────────────────────────────────────────────────

  int get unreadCount => _notifications.where((n) => !n.isRead).length;
  int get totalCredits => _courses.fold(0, (s, c) => s + c.credits);

  Map<String, List<ScheduleEntry>> get weeklySchedule {
    const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri'];
    final Map<String, List<ScheduleEntry>> schedule = {for (var d in days) d: []};
    for (final course in _courses) {
      for (final day in course.days.split(', ')) {
        final short = day.length >= 3 ? day.substring(0, 3) : day;
        if (schedule.containsKey(short)) {
          schedule[short]!.add(ScheduleEntry(
            courseCode: course.code, courseName: course.name,
            time: course.time, location: course.location, day: short,
          ));
        }
      }
    }
    for (final day in schedule.keys) {
      schedule[day]!.sort((a, b) => a.time.compareTo(b.time));
    }
    return schedule;
  }

  String gradeFromScore(double pct) {
    if (pct >= 0.93) return 'A';
    if (pct >= 0.90) return 'A-';
    if (pct >= 0.87) return 'B+';
    if (pct >= 0.83) return 'B';
    if (pct >= 0.80) return 'B-';
    if (pct >= 0.77) return 'C+';
    if (pct >= 0.73) return 'C';
    return 'D';
  }

  // ─── Auth listener ────────────────────────────────────────────────────────

  void listenToAuth() {
    _auth.authStateChanges.listen((user) async {
      _user = user;
      if (user != null) {
        await _loadAllData(user.uid, user.email ?? '');
      } else {
        _clearData();
      }
      notifyListeners();
    });
  }

  // ─── Sign In ──────────────────────────────────────────────────────────────

  Future<String?> signIn(String email, String password) async {
    _loading = true;
    _error = null;
    notifyListeners();
    try {
      final cred = await _auth.signIn(email, password);
      _user = cred.user;
      if (_user != null && !isProfessor) {
        await _db.seedData(_user!.uid, _user!.email ?? email);
        await _loadAllData(_user!.uid, _user!.email ?? email);
      }
      return null;
    } on FirebaseAuthException catch (e) {
      _error = _authError(e.code);
      return _error;
    } finally {
      _loading = false;
      notifyListeners();
    }
  }

  Future<void> signOut() async {
    await _auth.signOut();
    _clearData();
    _user = null;
    notifyListeners();
  }

  Future<String?> changePassword(String current, String newPass) async {
    final err = await _auth.reauthenticate(current);
    if (err != null) return err;
    await _auth.updatePassword(newPass);
    return null;
  }

  // ─── Profile ──────────────────────────────────────────────────────────────

  Future<void> updateProfile(Map<String, dynamic> data) async {
    if (_user == null) return;
    await _db.updateProfileField(_user!.uid, data);
    _profile = await _db.getProfile(_user!.uid);
    notifyListeners();
  }

  /// Replaces every field on the profile — used by the Admin panel's
  /// full-profile edit form (updateProfile only patches a few whitelisted
  /// fields, which isn't enough for e.g. studentId/major/year/enrollment).
  Future<void> updateFullProfile(StudentProfile p) async {
    if (_user == null) return;
    await _db.upsertProfile(p);
    _profile = await _db.getProfile(_user!.uid);
    notifyListeners();
  }

  // ─── Courses ──────────────────────────────────────────────────────────────

  Future<void> addCourse(Course course) async {
    if (_user == null) return;
    await _db.insertCourse(_user!.uid, course);
    await _refreshCourses();
  }

  Future<void> updateCourse(Course course) async {
    if (_user == null) return;
    await _db.updateCourse(_user!.uid, course);
    await _refreshCourses();
  }

  Future<void> deleteCourse(String courseId) async {
    if (_user == null) return;
    await _db.deleteCourse(_user!.uid, courseId);
    await _refreshCourses();
  }

  // ─── Assignments ──────────────────────────────────────────────────────────

  Future<void> addAssignment(String courseId, Assignment a) async {
    if (_user == null) return;
    await _db.insertAssignment(_user!.uid, courseId, a);
    await _refreshCourses();
  }

  Future<void> updateAssignment(String courseId, Assignment a) async {
    if (_user == null) return;
    await _db.updateAssignment(_user!.uid, courseId, a);
    await _refreshCourses();
  }

  Future<void> deleteAssignment(String courseId, String assignmentId) async {
    if (_user == null) return;
    await _db.deleteAssignment(_user!.uid, courseId, assignmentId);
    await _refreshCourses();
  }

  // ─── Calendar Events ──────────────────────────────────────────────────────

  Future<void> addCalendarEvent(CalendarEvent e) async {
    if (_user == null) return;
    await _db.insertCalendarEvent(_user!.uid, e);
    await _refreshEvents();
  }

  Future<void> updateCalendarEvent(CalendarEvent e) async {
    if (_user == null) return;
    await _db.updateCalendarEvent(_user!.uid, e);
    await _refreshEvents();
  }

  Future<void> deleteCalendarEvent(String eventId) async {
    if (_user == null) return;
    await _db.deleteCalendarEvent(_user!.uid, eventId);
    await _refreshEvents();
  }

  // ─── Notifications ────────────────────────────────────────────────────────

  Future<void> addNotification(AppNotification n) async {
    if (_user == null) return;
    await _db.insertNotification(_user!.uid, n);
    await _refreshNotifications();
  }

  Future<void> updateNotification(AppNotification n) async {
    if (_user == null) return;
    await _db.updateNotification(_user!.uid, n);
    await _refreshNotifications();
  }

  Future<void> markNotificationRead(String id) async {
    if (_user == null) return;
    await _db.markNotificationRead(_user!.uid, id);
    await _refreshNotifications();
  }

  Future<void> markAllNotificationsRead() async {
    if (_user == null) return;
    await _db.markAllNotificationsRead(_user!.uid);
    await _refreshNotifications();
  }

  Future<void> deleteNotification(String id) async {
    if (_user == null) return;
    await _db.deleteNotification(_user!.uid, id);
    await _refreshNotifications();
  }

  // ─── Professor ────────────────────────────────────────────────────────────
  // These act on *students'* rows (by their uid), not the signed-in user's.

  Future<List<TaughtCourse>> loadTaughtCourses() async {
    final name = professorName;
    if (name == null) return [];
    return _db.getTaughtCourses(name);
  }

  /// Updates one student's score and notifies that student.
  Future<void> gradeAssignment(CourseEnrollment e, Assignment a) async {
    if (!isProfessor) return;
    await _db.updateAssignment(e.uid, e.course.id, a);
    await _db.insertNotification(e.uid, AppNotification(
      id: '${e.uid}_grade_${DateTime.now().microsecondsSinceEpoch}',
      title: 'Grade Posted',
      body: 'Your grade for ${e.course.code} ${a.name} has been posted: ${a.score}/${a.total}',
      timeAgo: 'Just now', type: NotificationType.grade, actionLabel: 'Grades',
    ));
  }

  /// Adds a new assessment (score 0) to every enrolled student's copy of the course.
  Future<void> addAssessment(TaughtCourse c, String name, double weight, int total) async {
    if (!isProfessor) return;
    final ts = DateTime.now().microsecondsSinceEpoch;
    for (final e in c.students) {
      await _db.insertAssignment(e.uid, e.course.id, Assignment(
        id: '${e.uid}_${e.course.id}_$ts', name: name,
        weight: weight, score: 0, total: total,
      ));
    }
  }

  /// Sends an announcement notification to every enrolled student.
  Future<void> postAnnouncement(TaughtCourse c, String title, String body) async {
    if (!isProfessor) return;
    final ts = DateTime.now().microsecondsSinceEpoch;
    for (final e in c.students) {
      await _db.insertNotification(e.uid, AppNotification(
        id: '${e.uid}_ann_$ts', title: '${c.code}: $title', body: body,
        timeAgo: 'Just now', type: NotificationType.info, actionLabel: 'Courses',
      ));
    }
  }

  // ─── Data Loading ─────────────────────────────────────────────────────────

  Future<void> _loadAllData(String uid, String email) async {
    _profile = await _db.getProfile(uid);
    _courses = await _db.getCourses(uid);
    _events = await _db.getCalendarEvents(uid);
    _notifications = await _db.getNotifications(uid);
    notifyListeners();
  }

  Future<void> _refreshCourses() async {
    if (_user == null) return;
    _courses = await _db.getCourses(_user!.uid);
    notifyListeners();
  }

  Future<void> _refreshEvents() async {
    if (_user == null) return;
    _events = await _db.getCalendarEvents(_user!.uid);
    notifyListeners();
  }

  Future<void> _refreshNotifications() async {
    if (_user == null) return;
    _notifications = await _db.getNotifications(_user!.uid);
    notifyListeners();
  }

  void _clearData() {
    _profile = null;
    _courses = [];
    _events = [];
    _notifications = [];
  }

  String _authError(String code) {
    switch (code) {
      case 'user-not-found':     return 'No account found with this email.';
      case 'wrong-password':     return 'Incorrect password. Please try again.';
      case 'invalid-email':      return 'Please enter a valid email address.';
      case 'user-disabled':      return 'This account has been disabled.';
      case 'too-many-requests':  return 'Too many attempts. Please try again later.';
      case 'invalid-credential': return 'Invalid email or password.';
      default:                   return 'An error occurred. Please try again.';
    }
  }
}
