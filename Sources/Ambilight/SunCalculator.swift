import Foundation

/// Sunrise / sunset (NOAA general solar position algorithm), computed offline.
enum SunCalculator {
    enum Event { case sunrise, sunset }

    /// Returns the UTC instant of the event on the given calendar day (in the local time zone),
    /// or nil during polar day/night.
    static func time(of event: Event, on day: Date, latitude: Double, longitude: Double,
                     calendar: Calendar = .current) -> Date? {
        let startOfDay = calendar.startOfDay(for: day)
        guard let dayOfYear = calendar.ordinality(of: .day, in: .year, for: startOfDay) else { return nil }
        let daysInYear = Double(calendar.range(of: .day, in: .year, for: startOfDay)?.count ?? 365)

        // Fractional year (radians), evaluated at noon.
        let gamma = 2 * Double.pi / daysInYear * (Double(dayOfYear) - 1)
        let eqTime = 229.18 * (0.000075 + 0.001868 * cos(gamma) - 0.032077 * sin(gamma)
            - 0.014615 * cos(2 * gamma) - 0.040849 * sin(2 * gamma))
        let decl = 0.006918 - 0.399912 * cos(gamma) + 0.070257 * sin(gamma)
            - 0.006758 * cos(2 * gamma) + 0.000907 * sin(2 * gamma)
            - 0.002697 * cos(3 * gamma) + 0.00148 * sin(3 * gamma)

        let lat = latitude * .pi / 180
        let zenith = 90.833 * Double.pi / 180
        let cosHA = cos(zenith) / (cos(lat) * cos(decl)) - tan(lat) * tan(decl)
        guard (-1...1).contains(cosHA) else { return nil }
        let ha = acos(cosHA) * 180 / .pi

        let minutesUTC: Double = switch event {
        case .sunrise: 720 - 4 * (longitude + ha) - eqTime
        case .sunset: 720 - 4 * (longitude - ha) - eqTime
        }

        // Midnight UTC of this calendar date + minutes.
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        let comps = calendar.dateComponents([.year, .month, .day], from: startOfDay)
        guard let utcMidnight = utc.date(from: comps) else { return nil }
        return utcMidnight.addingTimeInterval(minutesUTC * 60)
    }
}
