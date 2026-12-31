import AppKit

/// The next event, video call links and the weather.
enum SelfTestCalendar {
    static func run(_ parts: [String], vm: NotchViewModel) -> String {
        func check(_ name: String, _ ok: Bool, _ got: Any = "") -> String { "\(ok ? "PASS" : "FAIL") \(name)\(ok ? "" : ": \(got)")\n" }
        let rest = parts.dropFirst().joined(separator: " ")

        switch parts.first ?? "" {
        case "event": vm.calendar.addSample(parts.dropFirst(2).joined(separator: " "), in: Double(parts[1]) ?? 60)
        case "noevents": vm.calendar.loadSample(); vm.nextEvent.look()
        case "soon":
            let shown = vm.activity == .event || vm.popup?.kind == .event
            return check("counting down to \(rest)", shown && vm.nextEvent.current?.title == rest, "\(String(describing: vm.activity)) \(vm.nextEvent.current?.title ?? "none")")
        case "quiet": return check(rest, vm.nextEvent.current == nil && vm.activity != .event, vm.nextEvent.current?.title ?? "")
        case "popup": return check("a pop-up names \(rest)", vm.popup?.kind == .event && vm.popup?.title == rest, vm.popup?.title ?? "none")
        case "tab": return check("opens on the \(rest) tab", vm.isExpanded && vm.tab.rawValue == rest, vm.tab)
        case "join": if let e = vm.nextEvent.current { vm.join(e) }
            return check("Join opens the call and closes the notch", SelfTest.notes.last == "join https://zoom.us/j/123456789" && !vm.isExpanded, SelfTest.notes)
        case "links": return links(check)
        case "picking": return picking(check)
        case "weather": vm.settings.weather = true; vm.settings.weatherCity = .init(name: "Lisbon", region: "Portugal", latitude: 38.71667, longitude: -9.13333); vm.weather.loadSample(vm.settings.weatherCity)
        case "noweather": vm.settings.weather = false; vm.settings.weatherCity = nil
        case "noforecast": return check("switched off, the forecast is gone", vm.weather.days.isEmpty)
        case "forecast": return forecast(check, vm: vm)
        default: return "FAIL no such cal command: \(parts.first ?? "")\n"
        }
        return ""
    }

    private static func links(_ check: (String, Bool, Any) -> String) -> String {
        let cases: [([String?], String?)] = [
            (["https://us02web.zoom.us/j/123?pwd=abc", nil, nil], "https://us02web.zoom.us/j/123?pwd=abc"),
            ([nil, "Room 4", "Join: https://meet.google.com/abc-defg-hij\nMore: https://support.google.com/x"], "https://meet.google.com/abc-defg-hij"),
            ([nil, "Microsoft Teams", "Join <https://teams.microsoft.com/l/meetup-join/19%3ameeting> or read https://teams.microsoft.com/meetingOptions/?x=1"], "https://teams.microsoft.com/l/meetup-join/19%3ameeting"),
            (["https://example.com/agenda", "https://facetime.apple.com/join#v=1", nil], "https://facetime.apple.com/join#v=1"),
            (["https://zoom.us.example.com/j/1", nil, nil], nil),
            (["https://example.com/?u=zoom.us/j/1", "Cafe", "See https://zoom.us/"], nil),
            ([nil, nil, nil], nil),
        ]
        return cases.enumerated().map { i, c in
            let got = MeetingLink.find(in: c.0)?.absoluteString
            return check("video call link \(i + 1)", got == c.1, got ?? "none")
        }.joined()
    }

    private static func picking(_ check: (String, Bool, Any) -> String) -> String {
        let now = Date()
        func event(_ name: String, _ minutes: Double, allDay: Bool = false) -> CalendarStore.Event {
            let s = now.addingTimeInterval(minutes * 60)
            return .init(id: name, title: name, start: s, end: s.addingTimeInterval(1800), isAllDay: allDay, color: .blue)
        }
        func pick(_ e: [CalendarStore.Event]) -> (String, Int) {
            let p = NextEvent.pick(e, at: now)
            return (p.show?.title ?? "none", p.again.map { Int(($0.timeIntervalSince(now) / 60).rounded()) } ?? -1)
        }
        var out = ""
        var got = pick([event("later", 40)])
        out += check("nothing shows until 10 minutes before", got == ("none", 30), got)
        got = pick([event("soon", 9), event("later", 40)])
        out += check("then it does, and looks again at the start", got == ("soon", 9), got)
        got = pick([event("on", -1), event("next", 5)])
        out += check("the next one beats the one that just started", got == ("next", 1), got)
        got = pick([event("on", -1)])
        out += check("it stays two minutes", got == ("on", 1), got)
        got = pick([event("over", -5), event("holiday", 3, allDay: true)])
        out += check("not what's under way or lasts all day", got == ("none", -1), got)
        let words = [600, 599, 61, 60, 1, 0, -30].map { NextEvent.countdown(to: now.addingTimeInterval($0), at: now) }
        out += check("the countdown", words == ["10 min", "10 min", "2 min", "1 min", "1 min", "Now", "Now"], words)
        return out
    }

    private static func forecast(_ check: (String, Bool, Any) -> String, vm: NotchViewModel) -> String {
        let w = Weather()
        var asked: [String] = [], answer: (String, Int) = ("", 0)
        w.send = { r, done in asked.append(r.url?.absoluteString ?? ""); done(answer.0.data(using: .utf8), answer.1) }
        func settle() { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        let paris = Weather.City(name: "Paris", region: "France", latitude: 48.85341, longitude: 2.3488)
        let start = Date()
        var out = ""

        w.refresh(paris, at: start); settle()
        out += check("no internet: nothing shown", asked.count == 1 && w.days.isEmpty, asked)
        out += check("only the rounded place is sent", asked[0].contains("latitude=48.85&longitude=2.35&") && !asked[0].contains("Paris") && asked[0].hasPrefix("https://api.open-meteo.com/v1/forecast?"), asked[0])

        answer = ("""
        {"latitude":48.86,"longitude":2.34,"timezone":"Europe/Paris","current":{"time":"2026-12-31T09:15","interval":900,"temperature_2m":4.6,"weather_code":3},
         "daily":{"time":["2026-12-31","2027-01-01","2027-01-02"],"weather_code":[61,0,null],"temperature_2m_max":[7.2,2.0,null],"temperature_2m_min":[3.1,-2.4,null],"precipitation_probability_max":[88,null,null]}}
        """, 200)
        w.refresh(paris, at: start.addingTimeInterval(5)); settle()
        out += check("tries again when it couldn't get through", asked.count == 2 && w.days.count == 2, "\(asked.count) \(w.days)")
        if w.days.count == 2 {
            out += check("reads the days", w.days[0] == .init(date: "2026-12-31", sky: .rain, high: 7.2, low: 3.1, chance: 88, now: 4.6) && w.days[1].now == nil, w.days)
            out += check("and says what to do about it", w.days.map(\.advice) == ["Take an umbrella", "Wrap up warm"], w.days.map(\.advice))
        }
        var day = DateComponents(); day.year = 2027; day.month = 1; day.day = 1
        let newYear = Calendar(identifier: .gregorian).date(from: day)!
        out += check("finds the day being looked at", w.day(newYear)?.sky == .clear && w.day(newYear.addingTimeInterval(20 * 86400)) == nil, w.day(newYear) as Any)
        w.refresh(paris, at: start.addingTimeInterval(60)); settle()
        out += check("asks at most every half hour", asked.count == 2, asked.count)
        w.refresh(paris, at: start.addingTimeInterval(3600)); settle()
        out += check("then again", asked.count == 3, asked.count)
        w.refresh(nil); settle()
        out += check("off means off", asked.count == 3 && w.days.isEmpty, asked.count)

        answer = (#"{"results":[{"id":1,"name":"Paris","latitude":48.85341,"longitude":2.3488,"country":"France","admin1":"Île-de-France"},{"id":2,"name":"Paris","latitude":33.66,"longitude":-95.55,"country":"United States","admin1":"Texas"}]}"#, 200)
        w.search(" Paris "); settle()
        out += check("finds cities", w.found?.map(\.full) == ["Paris, Île-de-France, France", "Paris, Texas, United States"], w.found as Any)
        answer = (#"{"generationtime_ms":0.5}"#, 200)
        w.search("Xyzzy"); settle()
        out += check("no such city", w.found == [], w.found as Any)

        let us = Locale(identifier: "en_US"), pt = Locale(identifier: "pt_PT")
        let shown = [Weather.degrees(0, locale: us), Weather.degrees(21.6, locale: pt), Weather.degrees(-0.2, locale: pt)]
        out += check("degrees the way the Mac does them", shown == ["32°", "22°", "0°"], shown)
        return out
    }
}
