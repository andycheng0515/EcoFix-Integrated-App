# EcoFix Unified App

This version uses one entrypoint only: `lib/main.dart`. It combines Member 1 and Member 2 in one signed-in app.

## Navigation

- Login / Register
- Home Dashboard with Pending, In Progress and Resolved statistics
- Submit Report with camera/gallery, form validation, GPS and SQLite
- My Reports and Report Details
- Nearby Facilities map
- Profile and Logout

## Run

From the project root (the folder containing `pubspec.yaml`):

```powershell
flutter pub get
flutter run
```

There is no second entrypoint required. The original Member 2 pages remain in their existing files and are reused by the unified `main.dart`.

Authentication and Dashboard currently use demo data. Report data continues to use the existing SQLite store. Replace `lib/data/auth_view_model.dart` with the real JWT/Firebase/API implementation once the backend contract is ready.
