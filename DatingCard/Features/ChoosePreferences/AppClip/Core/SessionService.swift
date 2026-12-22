//
//  SessionService.swift
//  DatingCard
//
//  Created by Arif Fathurrahman on 10/08/26.
//

import Foundation

enum SessionServiceError: LocalizedError {
    case notConfigured
    case invalidResponse
    case serverError(
        statusCode: Int,
        message: String
    )
    case sessionNotFound

    var errorDescription: String? {
        switch self {
        case .notConfigured:
            return "Firebase belum dikonfigurasi."

        case .invalidResponse:
            return "Respons server tidak valid."

        case let .serverError(statusCode, message):
            return "Server error \(statusCode): \(message)"

        case .sessionNotFound:
            return "Session tidak ditemukan."
        }
    }
}

/// Sesi preferensi di Cloud Firestore, diakses lewat REST API dengan `URLSession`.
///
/// Alur status: `waiting` (host membuat sesi) → `joined` (App Clip dibuka)
/// → `completed` (App Clip mengirim preferensi). Perubahan status yang tidak
/// valid ditolak oleh Security Rules (`firestore.rules`) dengan HTTP 403.
struct SessionService {
    private let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    // MARK: - Create Session

    func createSession(
        id: String
    ) async throws {
        let now = Date()

        let request = try makeRequest(
            method: "POST",
            queryItems: [
                URLQueryItem(name: "documentId", value: id)
            ],
            fields: [
                "status": FirestoreValue.string("waiting"),
                "selectedTopics": FirestoreValue.integers([]),
                "hatedTopics": FirestoreValue.integers([]),
                "createdAt": FirestoreValue.timestamp(now),
                // Dipakai Security Rules (sesi kedaluwarsa tidak bisa dibaca)
                // dan TTL policy (dokumen dihapus otomatis).
                "expireAt": FirestoreValue.timestamp(
                    now.addingTimeInterval(
                        FirebaseConfiguration.sessionLifetime
                    )
                )
            ]
        )

        try await send(request)
    }

    // MARK: - Fetch Session

    func fetchSession(
        id: String
    ) async throws -> ConversationSession {
        let request = try makeRequest(
            method: "GET",
            documentID: id
        )

        let data = try await send(request)

        guard
            let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
            let fields = json["fields"] as? [String: Any]
        else {
            throw SessionServiceError.invalidResponse
        }

        guard let status = FirestoreValue.decodeString(fields["status"]) else {
            throw SessionServiceError.invalidResponse
        }

        return ConversationSession(
            id: id,
            selectedTopics: FirestoreValue.decodeIntegers(fields["selectedTopics"]),
            hatedTopics: FirestoreValue.decodeIntegers(fields["hatedTopics"]),
            status: status,
            createdAt: FirestoreValue.decodeTimestamp(fields["createdAt"]),
            updatedAt: FirestoreValue.decodeTimestamp(fields["updatedAt"])
        )
    }

    // MARK: - Mark App Clip Joined

    /// Hanya berhasil jika status masih `waiting` (dijaga oleh Security Rules),
    /// sehingga sesi `completed` tidak bisa kembali menjadi `joined`.
    func markSessionAsJoined(
        sessionID: String
    ) async throws {
        let request = try makeRequest(
            method: "PATCH",
            documentID: sessionID,
            queryItems: updateQueryItems(
                fieldPaths: ["status", "updatedAt"]
            ),
            fields: [
                "status": FirestoreValue.string("joined"),
                "updatedAt": FirestoreValue.timestamp(Date())
            ]
        )

        try await send(request)
    }

    // MARK: - Submit Preferences

    func submitPreferences(
        sessionID: String,
        selectedTopics: [Int],
        hatedTopics: [Int]
    ) async throws {
        let request = try makeRequest(
            method: "PATCH",
            documentID: sessionID,
            queryItems: updateQueryItems(
                fieldPaths: ["status", "selectedTopics", "hatedTopics", "updatedAt"]
            ),
            fields: [
                "status": FirestoreValue.string("completed"),
                "selectedTopics": FirestoreValue.integers(selectedTopics),
                "hatedTopics": FirestoreValue.integers(hatedTopics),
                "updatedAt": FirestoreValue.timestamp(Date())
            ]
        )

        try await send(request)
    }

    // MARK: - Delete Session

    /// Catatan: Security Rules menolak delete dari client (HTTP 403).
    /// Sesi lama dihapus oleh TTL policy pada field `expireAt`.
    func deleteSession(
        id: String
    ) async throws {
        let request = try makeRequest(
            method: "DELETE",
            documentID: id
        )

        try await send(request)
    }

    // MARK: - Request Building

    /// Update hanya field di `fieldPaths`, dan gagal (bukan membuat dokumen baru)
    /// jika sesi tidak ada.
    private func updateQueryItems(
        fieldPaths: [String]
    ) -> [URLQueryItem] {
        fieldPaths.map {
            URLQueryItem(name: "updateMask.fieldPaths", value: $0)
        } + [
            URLQueryItem(name: "currentDocument.exists", value: "true")
        ]
    }

    private func makeRequest(
        method: String,
        documentID: String? = nil,
        queryItems: [URLQueryItem] = [],
        fields: [String: Any]? = nil
    ) throws -> URLRequest {
        guard FirebaseConfiguration.isConfigured else {
            throw SessionServiceError.notConfigured
        }

        var url = FirebaseConfiguration.sessionsEndpoint

        if let documentID {
            url.append(path: documentID)
        }

        guard var components = URLComponents(
            url: url,
            resolvingAgainstBaseURL: false
        ) else {
            throw SessionServiceError.invalidResponse
        }

        components.queryItems = queryItems + [
            URLQueryItem(name: "key", value: FirebaseConfiguration.apiKey)
        ]

        guard let requestURL = components.url else {
            throw SessionServiceError.invalidResponse
        }

        var request = URLRequest(url: requestURL)
        request.httpMethod = method

        request.setValue(
            "application/json",
            forHTTPHeaderField: "Content-Type"
        )

        request.setValue(
            "application/json",
            forHTTPHeaderField: "Accept"
        )

        // Diperlukan jika API key dibatasi ke aplikasi iOS di Google Cloud Console.
        if let bundleID = Bundle.main.bundleIdentifier {
            request.setValue(
                bundleID,
                forHTTPHeaderField: "X-Ios-Bundle-Identifier"
            )
        }

        if let fields {
            request.httpBody = try JSONSerialization.data(
                withJSONObject: ["fields": fields]
            )
        }

        return request
    }

    // MARK: - Sending

    @discardableResult
    private func send(
        _ request: URLRequest
    ) async throws -> Data {
        let (data, response) =
            try await session.data(for: request)

        guard let httpResponse =
                response as? HTTPURLResponse
        else {
            throw SessionServiceError.invalidResponse
        }

        print(
            "HTTP:",
            request.httpMethod ?? "-",
            httpResponse.statusCode,
            request.url?.path() ?? "-"
        )

        guard (200...299).contains(httpResponse.statusCode) else {
            if httpResponse.statusCode == 404 {
                throw SessionServiceError.sessionNotFound
            }

            let message = Self.errorMessage(from: data)

            print("Firestore Error:", message)

            throw SessionServiceError.serverError(
                statusCode: httpResponse.statusCode,
                message: message
            )
        }

        return data
    }

    /// Mengambil `error.message` dari respons error Firestore.
    private static func errorMessage(from data: Data) -> String {
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let error = json["error"] as? [String: Any],
           let message = error["message"] as? String {
            return message
        }

        return String(data: data, encoding: .utf8) ?? "Unknown error"
    }
}

// MARK: - Firestore Value Encoding

/// Format nilai Firestore REST, misalnya `{"stringValue": "waiting"}` atau
/// `{"arrayValue": {"values": [{"integerValue": "3"}]}}`.
private enum FirestoreValue {
    static func string(_ value: String) -> [String: Any] {
        ["stringValue": value]
    }

    static func integers(_ values: [Int]) -> [String: Any] {
        guard !values.isEmpty else {
            return ["arrayValue": [String: Any]()]
        }

        // Firestore mengirim dan menerima int64 sebagai string.
        return [
            "arrayValue": [
                "values": values.map { ["integerValue": String($0)] }
            ]
        ]
    }

    static func timestamp(_ date: Date) -> [String: Any] {
        ["timestampValue": date.ISO8601Format()]
    }

    static func decodeString(_ value: Any?) -> String? {
        (value as? [String: Any])?["stringValue"] as? String
    }

    static func decodeIntegers(_ value: Any?) -> [Int] {
        guard
            let array = (value as? [String: Any])?["arrayValue"] as? [String: Any],
            let values = array["values"] as? [[String: Any]]
        else {
            // Array kosong dikirim tanpa key "values".
            return []
        }

        return values.compactMap { item in
            if let text = item["integerValue"] as? String {
                return Int(text)
            }

            return item["integerValue"] as? Int
        }
    }

    static func decodeTimestamp(_ value: Any?) -> Date? {
        guard let text = (value as? [String: Any])?["timestampValue"] as? String else {
            return nil
        }

        // Firestore bisa mengembalikan pecahan detik hingga 9 digit
        // (mis. ".123456789Z"); buang pecahannya sebelum parsing.
        let withoutFraction = text.replacing(/\.\d+/, with: "")

        return try? Date(withoutFraction, strategy: .iso8601)
    }
}
