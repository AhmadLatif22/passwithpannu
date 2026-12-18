import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../features/admin/account_deletions/account_deletion_admin_page.dart';
import '../../features/admin/announcements/announcements_admin_page.dart';
import '../../features/admin/availability/availability_page.dart';
import '../../features/admin/bookings/admin_booking_detail_page.dart';
import '../../features/admin/bookings/admin_bookings_page.dart';
import '../../features/admin/dashboard/dashboard_page.dart';
import '../../features/admin/diary/diary_page.dart';
import '../../features/admin/driving_tests/driving_tests_page.dart';
import '../../features/admin/requests/requests_page.dart';
import '../../features/admin/settings/settings_page.dart';
import '../../features/admin/shared/admin_shell.dart';
import '../../features/admin/students/invite_student_page.dart';
import '../../features/admin/students/student_detail_page.dart';
import '../../features/admin/students/students_page.dart';

import '../../features/auth/presentation/auth_providers.dart';
import '../../features/auth/presentation/forgot_password_page.dart';
import '../../features/auth/presentation/login_page.dart';
import '../../features/auth/presentation/splash_page.dart';
import '../../features/auth/presentation/unauthorized_page.dart';

import '../../features/bookings/presentation/booking_confirmation_page.dart';
import '../../features/bookings/presentation/booking_detail_page.dart';
import '../../features/bookings/presentation/flow/booking_flow_page.dart';
import '../../features/bookings/presentation/lessons_page.dart';

import '../../features/home/presentation/home_page.dart';
import '../../features/home/presentation/student_shell.dart';

import '../../features/notifications/presentation/notifications_page.dart';
import '../../features/profile/presentation/profile_page.dart';
import '../../features/progress/edit_progress_page.dart';
import '../../features/progress/progress_page.dart';
import '../../features/terms/terms_page.dart';

const _authPages = {'/login', '/forgot'};

/// Authentication and role-based routing.
///
/// Rules:
/// - Loading authentication state -> splash.
/// - Signed-out users -> login.
/// - Admins -> admin dashboard.
/// - Active students with accepted terms -> student home.
/// - Genuine first-time invitations -> Terms acceptance.
/// - Previously accepted but inactive students -> unauthorized.
/// - Students cannot access admin routes.
///
/// Firestore rules and Cloud Functions remain responsible
/// for enforcing authorization.
final routerProvider = Provider<GoRouter>((ref) {
  final refresh = ValueNotifier<int>(0);

  ref.listen(authSessionProvider, (_, __) {
    refresh.value++;
  });

  ref.listen(currentUserProvider, (_, __) {
    refresh.value++;
  });

  ref.onDispose(refresh.dispose);

  String? redirect(BuildContext context, GoRouterState state) {
    final session = ref.read(authSessionProvider);
    final loc = state.matchedLocation;
    final firebaseUser = FirebaseAuth.instance.currentUser;

    // 1. Wait for authentication state.
    if (session.isLoading || session.hasError) {
      return loc == '/splash' ? null : '/splash';
    }

    final s = session.valueOrNull;

    // 2. Handle signed-out users.
    if (s == null) {
      if (firebaseUser != null) {
        return loc == '/splash' ? null : '/splash';
      }

      return _authPages.contains(loc) ? null : '/login';
    }

    // 3. Check student account status and Terms acceptance.
    if (!s.isAdmin) {
      final profile = ref.read(currentUserProvider);

      if (profile.isLoading || profile.hasError) {
        return loc == '/splash' ? null : '/splash';
      }

      final p = profile.valueOrNull;

      // The authenticated student has no Firestore profile.
      if (p == null) {
        return loc == '/unauthorized' ? null : '/unauthorized';
      }

      // 4. Identify genuine pending invitations.
      //
      // A newly invited student:
      // - Is not yet active.
      // - Has not accepted the Terms.
      // - Has no recorded Terms version.
      // - Has an invitation awaiting activation.
      //
      // The backend must also verify the invitation
      // and check whether an acceptance record exists.
      final isPendingInvitation =
          !p.isActive &&
              !p.termsAccepted &&
              p.termsVersion == null &&
              (p.invitationStatus == 'invited' || p.invitationStatus == 'sent');

      // 5. Inactive existing students must not be
      // redirected to Terms acceptance.
      //
      // This prevents an already-accepted student
      // from repeatedly seeing the Terms screen.
      if (!p.isActive && !isPendingInvitation) {
        return loc == '/unauthorized' ? null : '/unauthorized';
      }

      // 6. Require Terms acceptance when necessary.
      //
      // Newly invited students must accept before
      // their accounts become active.
      //
      // Active students with an outdated Terms version
      // must also be sent to the acceptance screen.
      if (isPendingInvitation || (p.isActive && p.termsVersion != '1.1')) {
        return loc == '/terms/accept' ? null : '/terms/accept';
      }

      // 7. Prevent accepted students from returning
      // to the mandatory acceptance screen.
      if (loc == '/terms/accept') {
        return '/home';
      }
    }

    // 8. Select the correct home screen.
    final inAdminArea = s.isAdmin;
    final home = inAdminArea ? '/admin' : '/home';

    // 9. Redirect authenticated users away
    // from login and splash screens.
    if (loc == '/splash' || _authPages.contains(loc)) {
      return home;
    }

    // 10. Restrict admin area to admins.
    if (inAdminArea && !loc.startsWith('/admin')) {
      return '/admin';
    }

    // 11. Prevent students from entering admin routes.
    if (!inAdminArea && loc.startsWith('/admin')) {
      return '/home';
    }

    return null;
  }

  final router = GoRouter(
    initialLocation: '/splash',
    refreshListenable: refresh,
    redirect: redirect,
    routes: [
      // ==========================================
      // AUTHENTICATION
      // ==========================================
      GoRoute(path: '/splash', builder: (_, __) => const SplashPage()),

      GoRoute(path: '/login', builder: (_, __) => const LoginPage()),

      GoRoute(path: '/forgot', builder: (_, __) => const ForgotPasswordPage()),

      GoRoute(
        path: '/unauthorized',
        builder: (_, __) => const UnauthorizedPage(),
      ),

      // ==========================================
      // STUDENT NAVIGATION
      // ==========================================
      StatefulShellRoute.indexedStack(
        builder: (_, __, shell) => StudentShell(navigationShell: shell),
        branches: [
          // Home
          StatefulShellBranch(
            routes: [
              GoRoute(path: '/home', builder: (_, __) => const HomePage()),
            ],
          ),

          // Request a lesson
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/book',
                builder: (_, __) => const BookingFlowPage(),
              ),
            ],
          ),

          // Lessons
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/lessons',
                builder: (_, __) => const LessonsPage(),
              ),
            ],
          ),

          // Driving progress
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/progress',
                builder: (_, __) => const ProgressPage(),
              ),
            ],
          ),

          // Student profile
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/profile',
                builder: (_, __) => const ProfilePage(),
              ),
            ],
          ),
        ],
      ),

      // ==========================================
      // STUDENT ADDITIONAL ROUTES
      // ==========================================
      GoRoute(
        path: '/lesson/:id',
        builder: (_, state) =>
            BookingDetailPage(bookingId: state.pathParameters['id']!),
      ),

      GoRoute(
        path: '/book/confirmation/:id',
        builder: (_, state) =>
            BookingConfirmationPage(bookingId: state.pathParameters['id']!),
      ),

      GoRoute(path: '/terms', builder: (_, __) => const TermsPage()),

      GoRoute(
        path: '/terms/accept',
        builder: (_, __) => const TermsPage(requiredAcceptance: true),
      ),

      GoRoute(
        path: '/notifications',
        builder: (_, __) => const NotificationsPage(),
      ),

      // ==========================================
      // INSTRUCTOR / ADMIN NAVIGATION
      // ==========================================
      ShellRoute(
        builder: (_, state, child) =>
            AdminShell(location: state.matchedLocation, child: child),
        routes: [
          // Dashboard
          GoRoute(path: '/admin', builder: (_, __) => const DashboardPage()),

          // Diary
          GoRoute(path: '/admin/diary', builder: (_, __) => const DiaryPage()),

          // Bookings
          GoRoute(
            path: '/admin/bookings',
            builder: (_, __) => const AdminBookingsPage(),
          ),

          // Booking details
          GoRoute(
            path: '/admin/bookings/:id',
            builder: (_, state) =>
                AdminBookingDetailPage(bookingId: state.pathParameters['id']!),
          ),

          // Students
          GoRoute(
            path: '/admin/students',
            builder: (_, __) => const StudentsPage(),
          ),

          // Invite student
          GoRoute(
            path: '/admin/students/invite',
            builder: (_, __) => const InviteStudentPage(),
          ),

          // Driving tests
          GoRoute(
            path: '/admin/driving-tests',
            builder: (_, __) => const DrivingTestsPage(),
          ),

          // Edit driving progress
          GoRoute(
            path: '/admin/students/:id/progress',
            builder: (_, state) => EditProgressPage(
              key: ValueKey(state.pathParameters['id']!),
              studentId: state.pathParameters['id']!,
            ),
          ),

          // Student details
          GoRoute(
            path: '/admin/students/:id',
            builder: (_, state) =>
                StudentDetailPage(studentId: state.pathParameters['id']!),
          ),

          // Lesson requests
          GoRoute(
            path: '/admin/requests',
            builder: (_, __) => const RequestsPage(),
          ),

          // Instructor availability
          GoRoute(
            path: '/admin/availability',
            builder: (_, __) => const AvailabilityPage(),
          ),

          GoRoute(
            path: '/admin/account-deletions',
            builder: (_, __) => const AccountDeletionAdminPage(),
          ),

          GoRoute(
            path: '/admin/announcements',
            builder: (_, __) => const AnnouncementsAdminPage(),
          ),

          // Settings
          GoRoute(
            path: '/admin/settings',
            builder: (_, __) => const SettingsPage(),
          ),

          // Instructor notifications
          GoRoute(
            path: '/admin/notifications',
            builder: (_, __) => const NotificationsPage(),
          ),
        ],
      ),
    ],
  );

  ref.onDispose(router.dispose);

  return router;
});
