import Foundation
import XCTest
@testable import NotchBoxCore

final class GoogleCalendarTests: XCTestCase {

    func testRequiredScopeIsLeastPrivilegeReadOnly() {
        XCTAssertEqual(
            GoogleCalendarOAuth.requiredScope,
            "https://www.googleapis.com/auth/calendar.events.readonly"
        )
        XCTAssertEqual(
            GoogleCalendarStore.requiredScope,
            "https://www.googleapis.com/auth/calendar.events.readonly"
        )
    }

    func testPKCEGenerationAndDeterminism() {
        let pair1 = GoogleCalendarOAuth.generatePKCE()
        let pair2 = GoogleCalendarOAuth.generatePKCE()

        XCTAssertEqual(pair1.method, "S256")
        XCTAssertGreaterThanOrEqual(pair1.codeVerifier.count, 43)
        XCTAssertLessThanOrEqual(pair1.codeVerifier.count, 128)
        XCTAssertEqual(pair1.codeChallenge.count, 43)
        XCTAssertNotEqual(pair1.codeVerifier, pair2.codeVerifier)

        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_")
        XCTAssertTrue(pair1.codeVerifier.unicodeScalars.allSatisfy { allowed.contains($0) })
        XCTAssertTrue(pair1.codeChallenge.unicodeScalars.allSatisfy { allowed.contains($0) })
        XCTAssertFalse(pair1.codeVerifier.contains("="))
        XCTAssertFalse(pair1.codeChallenge.contains("="))

        // Deterministic challenge matches verifier
        XCTAssertEqual(GoogleCalendarOAuth.codeChallenge(for: pair1.codeVerifier), pair1.codeChallenge)

        // RFC 7636 Appendix B test vector
        let rfcVerifier = "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"
        let expectedChallenge = "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM"
        XCTAssertEqual(GoogleCalendarOAuth.codeChallenge(for: rfcVerifier), expectedChallenge)
    }

    func testAuthURLConstruction() throws {
        let pkce = GoogleCalendarOAuth.generatePKCE()
        let redirect = "http://127.0.0.1:54321/callback"
        let state = "test-state-123"
        let clientID = "1234567890-abc.apps.googleusercontent.com"

        let url = try XCTUnwrap(
            GoogleCalendarOAuth.buildAuthURL(
                clientID: clientID,
                redirectURI: redirect,
                codeChallenge: pkce.codeChallenge,
                state: state
            )
        )

        XCTAssertEqual(url.scheme, "https")
        XCTAssertEqual(url.host, "accounts.google.com")
        XCTAssertEqual(url.path, "/o/oauth2/v2/auth")

        let comps = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
        let query = Dictionary(uniqueKeysWithValues: (comps.queryItems ?? []).compactMap { item -> (String, String)? in
            guard let v = item.value else { return nil }
            return (item.name, v)
        })

        XCTAssertEqual(query["client_id"], clientID)
        XCTAssertEqual(query["redirect_uri"], redirect)
        XCTAssertEqual(query["response_type"], "code")
        XCTAssertEqual(query["scope"], "https://www.googleapis.com/auth/calendar.events.readonly")
        XCTAssertEqual(query["code_challenge"], pkce.codeChallenge)
        XCTAssertEqual(query["code_challenge_method"], "S256")
        XCTAssertEqual(query["access_type"], "offline")
        XCTAssertEqual(query["state"], state)
    }

    func testParseEventsTimedAllDayCancelledAndJoinLinks() throws {
        let json = """
        {
          "items": [
            {
              "id": "evt-cancelled",
              "status": "cancelled",
              "summary": "Cancelled Sync",
              "start": { "dateTime": "2026-05-14T09:00:00Z" },
              "end": { "dateTime": "2026-05-14T09:30:00Z" }
            },
            {
              "id": "evt-hangout",
              "status": "confirmed",
              "summary": "Design Review",
              "location": "Room 4B",
              "htmlLink": "https://calendar.google.com/calendar/event?eid=design",
              "hangoutLink": "https://meet.google.com/abc-defg-hij",
              "organizer": { "displayName": "Alice Chen", "email": "alice@example.com" },
              "start": { "dateTime": "2026-05-14T15:00:00Z" },
              "end": { "dateTime": "2026-05-14T15:45:00Z" }
            },
            {
              "id": "evt-conf",
              "status": "confirmed",
              "summary": "Sprint Planning",
              "htmlLink": "https://calendar.google.com/calendar/event?eid=sprint",
              "conferenceData": {
                "entryPoints": [
                  { "entryPointType": "phone", "uri": "tel:+1-555-0100" },
                  { "entryPointType": "video", "uri": "https://meet.google.com/xyz-uvwx-yz" }
                ]
              },
              "organizer": { "email": "pm@example.com" },
              "start": { "dateTime": "2026-05-14T16:00:00.000Z" },
              "end": { "dateTime": "2026-05-14T17:00:00.000Z" }
            },
            {
              "id": "evt-zoom-loc",
              "status": "confirmed",
              "summary": "Customer Call",
              "location": "https://acme.zoom.us/j/9876543210?pwd=xyz",
              "start": { "dateTime": "2026-05-14T18:00:00Z" },
              "end": { "dateTime": "2026-05-14T18:30:00Z" }
            },
            {
              "id": "evt-desc-teams",
              "status": "confirmed",
              "summary": "Partner Sync",
              "description": "Agenda: https://example.com/doc\\nJoin here: https://teams.microsoft.com/l/meetup-join/19%3ameeting_123.",
              "start": { "dateTime": "2026-05-14T19:00:00Z" },
              "end": { "dateTime": "2026-05-14T19:30:00Z" }
            },
            {
              "id": "evt-allday",
              "status": "confirmed",
              "summary": "Company Offsite",
              "start": { "date": "2026-05-14" },
              "end": { "date": "2026-05-15" }
            }
          ]
        }
        """

        var utcCal = Calendar(identifier: .gregorian)
        utcCal.timeZone = TimeZone(secondsFromGMT: 0)!

        let events = try GoogleCalendarAPI.parseEvents(from: Data(json.utf8), calendar: utcCal)

        // Cancelled event must be excluded
        XCTAssertEqual(events.count, 5)
        XCTAssertFalse(events.contains(where: { $0.id == "evt-cancelled" }))

        // All-day event at 00:00 UTC sorts first
        let allDay = try XCTUnwrap(events.first(where: { $0.id == "evt-allday" }))
        XCTAssertTrue(allDay.isAllDay)
        XCTAssertEqual(allDay.title, "Company Offsite")
        XCTAssertNil(allDay.joinURL)

        // hangoutLink event
        let hangout = try XCTUnwrap(events.first(where: { $0.id == "evt-hangout" }))
        XCTAssertFalse(hangout.isAllDay)
        XCTAssertEqual(hangout.title, "Design Review")
        XCTAssertEqual(hangout.location, "Room 4B")
        XCTAssertEqual(hangout.organizerName, "Alice Chen")
        XCTAssertEqual(hangout.joinURL?.absoluteString, "https://meet.google.com/abc-defg-hij")
        XCTAssertEqual(hangout.htmlLink?.absoluteString, "https://calendar.google.com/calendar/event?eid=design")
        XCTAssertEqual(hangout.meetingProviderName, "Meet")

        // conferenceData video entry point (skips phone entry point)
        let conf = try XCTUnwrap(events.first(where: { $0.id == "evt-conf" }))
        XCTAssertEqual(conf.joinURL?.absoluteString, "https://meet.google.com/xyz-uvwx-yz")
        XCTAssertEqual(conf.organizerName, "pm@example.com")

        // Zoom in location
        let zoom = try XCTUnwrap(events.first(where: { $0.id == "evt-zoom-loc" }))
        XCTAssertEqual(zoom.joinURL?.absoluteString, "https://acme.zoom.us/j/9876543210?pwd=xyz")
        XCTAssertEqual(zoom.meetingProviderName, "Zoom")

        // Teams in description (ignores example.com agenda link and strips trailing period)
        let teams = try XCTUnwrap(events.first(where: { $0.id == "evt-desc-teams" }))
        XCTAssertEqual(teams.joinURL?.absoluteString, "https://teams.microsoft.com/l/meetup-join/19%3ameeting_123")
        XCTAssertEqual(teams.meetingProviderName, "Teams")
    }

    func testExtractJoinURLPriorityAndFallbacks() {
        // Priority 1: hangoutLink wins over conferenceData and location
        let p1 = GoogleCalendarAPI.extractJoinURL(
            hangoutLink: "https://meet.google.com/aaa-bbbb-ccc",
            conferenceEntryPoints: [(type: "video", uri: "https://zoom.us/j/111")],
            location: "https://teams.microsoft.com/l/meetup-join/222",
            description: "https://acme.webex.com/meet/333"
        )
        XCTAssertEqual(p1?.absoluteString, "https://meet.google.com/aaa-bbbb-ccc")

        // Priority 2: conferenceData video wins over location/description
        let p2 = GoogleCalendarAPI.extractJoinURL(
            hangoutLink: nil,
            conferenceEntryPoints: [
                (type: "more", uri: "https://example.com/more"),
                (type: "video", uri: "https://zoom.us/j/111222")
            ],
            location: "https://meet.google.com/zzz-yyyy-xxx",
            description: nil
        )
        XCTAssertEqual(p2?.absoluteString, "https://zoom.us/j/111222")

        // Priority 3: Meet URL in description with trailing punctuation
        let p3 = GoogleCalendarAPI.extractJoinURL(
            hangoutLink: nil,
            conferenceEntryPoints: [],
            location: "Conference Room A",
            description: "Please join (https://meet.google.com/def-ghij-klm)."
        )
        XCTAssertEqual(p3?.absoluteString, "https://meet.google.com/def-ghij-klm")

        // Non-meeting URLs are ignored
        let none = GoogleCalendarAPI.extractJoinURL(
            hangoutLink: nil,
            conferenceEntryPoints: [],
            location: "https://maps.google.com/?q=123+Main+St",
            description: "Notes at https://docs.google.com/document/d/123"
        )
        XCTAssertNil(none)
    }
}
