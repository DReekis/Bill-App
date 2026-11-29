# PricePilot Bill (Billket)

An enterprise-ready, offline-first billing, invoicing, and business management application designed for Indian retail, wholesale, and distribution businesses.

---

## 🌟 Key Features

- **Billing & Invoicing**: Fast GST-compliant invoicing, multi-rate tax calculations (CGST/SGST/IGST), discount handling, and thermal / PDF printing.
- **Inventory & Stock Management**: Real-time stock tracking, low-stock alerts, multi-category organization, and physical/camera barcode scanner support.
- **Customer & Supplier Khata**: Complete ledger tracking, payment in / payment out recording, credit limits, and balance reminders.
- **Compliance & Reporting**: GSTR-1, GSTR-2B reconciliation reports, HSN tax summaries, E-Way Bill and E-Invoice support.
- **Offline-First with Cloud Sync**: Local SQLite ledger for zero-latency offline operations with secure delta sync to cloud services.
- **Multi-Role Access Control**: Role-based permissions (Admin, Biller, Inventory Manager, Staff).

---

## 🏗️ Architecture & Tech Stack

- **Client App (`/app`)**: Built with [Flutter](https://flutter.dev/) (Dart 3.x), targeting Android (smartphones & POS tablets), Windows Desktop, and Web.
  - State Management: `provider`
  - Local Database: `sqflite` (SQLite)
  - Navigation: `go_router`
  - UI: Material 3 Design
- **Backend Service (`/backend`)**: Built with [Fastify](https://fastify.dev/) and TypeScript.
  - Database: PostgreSQL with [Prisma ORM](https://www.prisma.io/)
  - Authentication: JWT with 2FA OTP verification
  - Sync Engine: Differential delta synchronization

---

## 🚀 Getting Started

### Prerequisites

- **Flutter SDK**: 3.22.x or higher
- **Dart SDK**: 3.4.x or higher
- **Node.js**: 20.x or higher & npm 9+
- **Android SDK**: API 34+ (for Android builds)
- **Docker**: (Optional) For running PostgreSQL locally

---

### Running the Mobile Client

```bash
cd app
flutter pub get
flutter run
```

### Running the Backend

```bash
cd backend
npm install
npx prisma generate
npm run dev
```

---

## 📦 Build Instructions

### Android Build
```bash
cd app
flutter pub get
flutter build apk --release          # Universal release APK
flutter build appbundle --release    # Production AAB for Google Play Store
```

### Windows Desktop Build
```bash
cd app
flutter build windows --release
```

### Web Build
```bash
cd app
flutter build web --release
```

### Backend Production Build
```bash
cd backend
npm install
npm run build
npm start
```

---

## 🧪 Testing

### Client Test Suite
```bash
cd app
flutter test
```

### Backend Test Suite
```bash
cd backend
npm test
```
