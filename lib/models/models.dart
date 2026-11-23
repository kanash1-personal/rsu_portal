// lib/models/models.dart
// Pure Dart models — no Firebase imports needed (DatabaseService maps Firestore docs).

// ─── Student Profile ──────────────────────────────────────────────────────

class StudentProfile {
  final String uid;
  final String name;
  final String email;
  final String studentId;
  final String major;
  final String year;
  final String phone;
  final String address;
  final String enrollmentStatus;
  final String startDate;
  final String expectedGraduation;
  final double gpa;

  const StudentProfile({
    required this.uid, required this.name, required this.email,
    required this.studentId, required this.major, required this.year,
    required this.phone, required this.address, required this.enrollmentStatus,
    required this.startDate, required this.expectedGraduation, required this.gpa,
  });

  StudentProfile copyWith({String? name, String? email, String? phone, String? address, double? gpa}) {
    return StudentProfile(
      uid: uid, name: name ?? this.name, email: email ?? this.email,
      studentId: studentId, major: major, year: year,
      phone: phone ?? this.phone, address: address ?? this.address,
      enrollmentStatus: enrollmentStatus, startDate: startDate,
      expectedGraduation: expectedGraduation, gpa: gpa ?? this.gpa,
    );
  }
}

// ─── Course ───────────────────────────────────────────────────────────────

class Course {
  final String id;
  final String code;
  final String name;
  final String instructor;
  final String time;
  final String location;
  final String days;
  final int credits;
  final String colorHex;
  List<Assignment> assignments;

  Course({
    required this.id, required this.code, required this.name,
    required this.instructor, required this.time, required this.location,
    required this.days, required this.credits, required this.colorHex,
    this.assignments = const [],
  });

  /// Weighted course score in 0..1 (sum of percentage × weight).
  double get weightedScore =>
      assignments.fold(0.0, (s, a) => s + a.percentage * a.weight);
}

// ─── Professor view ───────────────────────────────────────────────────────

/// One student's copy of a course (courses/assignments are stored per student).
class CourseEnrollment {
  final String uid;
  final String studentName;
  final String studentId;
  final Course course;

  const CourseEnrollment({
    required this.uid, required this.studentName,
    required this.studentId, required this.course,
  });
}

/// A course a professor teaches, aggregated across every enrolled student.
class TaughtCourse {
  final String code;
  final String name;
  final String time;
  final String location;
  final String days;
  final String colorHex;
  final List<CourseEnrollment> students;

  const TaughtCourse({
    required this.code, required this.name, required this.time,
    required this.location, required this.days, required this.colorHex,
    required this.students,
  });

  double get classAverage => students.isEmpty
      ? 0.0
      : students.fold(0.0, (s, e) => s + e.course.weightedScore) / students.length;
}

// ─── Assignment ───────────────────────────────────────────────────────────

class Assignment {
  final String id;
  final String name;
  final double weight;
  final int score;
  final int total;

  const Assignment({
    required this.id, required this.name, required this.weight,
    required this.score, required this.total,
  });

  double get percentage => total > 0 ? score / total : 0.0;
}

// ─── Schedule Entry ───────────────────────────────────────────────────────

class ScheduleEntry {
  final String courseCode;
  final String courseName;
  final String time;
  final String location;
  final String day;

  const ScheduleEntry({
    required this.courseCode, required this.courseName,
    required this.time, required this.location, required this.day,
  });
}

// ─── Calendar Event ───────────────────────────────────────────────────────

class CalendarEvent {
  final String id;
  final String title;
  final String courseCode;
  final String time;
  final DateTime date;
  final EventType type;

  const CalendarEvent({
    required this.id, required this.title, required this.courseCode,
    required this.time, required this.date, required this.type,
  });
}

enum EventType { exam, assignment, event, holiday }

// ─── App Notification ─────────────────────────────────────────────────────

class AppNotification {
  final String id;
  final String title;
  final String body;
  final String timeAgo;
  final NotificationType type;
  final String actionLabel;
  bool isRead;

  AppNotification({
    required this.id, required this.title, required this.body,
    required this.timeAgo, required this.type, required this.actionLabel,
    this.isRead = false,
  });
}

enum NotificationType { grade, deadline, cancelled, info }
