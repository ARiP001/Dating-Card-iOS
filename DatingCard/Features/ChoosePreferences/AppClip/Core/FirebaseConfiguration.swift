//
//  FirebaseConfiguration.swift
//  DatingCard
//
//  Created by Arif Fathurrahman on 10/08/26.
//

import Foundation

/// Konfigurasi Cloud Firestore yang diakses lewat REST API (tanpa Firebase SDK,
/// supaya ukuran App Clip tidak membengkak).
///
/// Keamanan data diatur oleh Firestore Security Rules (`firestore.rules` di root
/// repo), bukan oleh API key. API key Firebase memang ditujukan untuk client.
enum FirebaseConfiguration {
    /// Project ID dari Firebase Console → Project settings → General.
    static let projectID = "ourkisah-57de0"

    /// `API_KEY` dari GoogleService-Info.plist (atau Web API Key di Project settings).
    static let apiKey = "AIzaSyBrsBrVUv3MVh2vrNxE2Mvk810HLw0F9R4"

    /// Koleksi Firestore tempat dokumen sesi disimpan.
    static let sessionsCollection = "sessions"

    /// Berapa lama sesi boleh dibaca/diubah sebelum dianggap kedaluwarsa.
    static let sessionLifetime: TimeInterval = 24 * 60 * 60

    static var isConfigured: Bool {
        !projectID.isEmpty && !projectID.hasPrefix("YOUR_")
            && !apiKey.isEmpty && !apiKey.hasPrefix("YOUR_")
    }

    static var sessionsEndpoint: URL {
        URL(
            string: "https://firestore.googleapis.com/v1/projects/\(projectID)/databases/(default)/documents/\(sessionsCollection)"
        )!
    }
}
