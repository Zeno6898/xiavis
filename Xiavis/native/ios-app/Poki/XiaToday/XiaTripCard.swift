import SwiftUI

/// One glance at each local clock, even if the phone has already crossed the border.
@MainActor
struct XiaTripCard: View {
    let plan: XiaTravelPlan
    let now: Date
    var opensDetail = true
    @Environment(\.dynamicTypeSize) private var size

    // A manual adjustment changes the saved instants, not the two station names.
    // Project those instants back into the known ticket zones without mutating the receipt.
    private var summary: XiaTripFields? {
        guard var fields = plan.itinerary else { return nil }
        if plan.automatic { return fields }
        guard let departure = plan.departureAt else { return nil }
        fields.dayKey = XiaTripFields.day(of: departure, zone: fields.zoneID)
        fields.departureText = clock(departure, zoneID: fields.zoneID)
        if let arrival = plan.destinationAt, arrival > departure {
            fields.destinationText = clock(arrival, zoneID: fields.destinationZoneID)
        } else {
            fields.destinationText = nil
        }
        return fields
    }

    private func clock(_ value: Date, zoneID: String?) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zoneID.flatMap { TimeZone(identifier: $0) } ?? .current
        return String(format: "%02d:%02d", calendar.component(.hour, from: value), calendar.component(.minute, from: value))
    }

    private var status: String {
        if plan.cancelledAt != nil { return "已取消" }
        if plan.destinationSeenAt != nil { return "已到达附近" }
        if plan.isPast(at: now) { return "已结束" }
        if let date = plan.departureAt, date <= now { return "已过出发时间" }
        if plan.departureAt == nil { return "时间待核对" }
        return plan.automatic ? "已出票" : plan.edited == true ? "已调整" : "已保存"
    }

    private var badge: String {
        guard let day = summary?.dayKey else { return status }
        let pieces = day.split(separator: "-")
        guard pieces.count == 3, let m = Int(pieces[1]), let d = Int(pieces[2]) else { return day }
        let currentYear = XiaTripFields.day(of: now, zone: summary?.zoneID).prefix(4)
        let year = currentYear == pieces[0] ? "" : String(pieces[0]) + "年"
        return "\(year)\(m)月\(d)日 · \(status)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            ViewThatFits(in: .horizontal) {
                HStack { heading.fixedSize(); Spacer(minLength: 8); stamp.fixedSize() }
                VStack(alignment: .leading, spacing: 6) { heading; stamp }
            }
            if let fields = summary, let from = fields.origin, let to = fields.destination,
               let time = fields.departureText, fields.dayKey != nil {
                let stacked = VStack(alignment: .leading, spacing: 14) {
                    endpoint(from, clock: time, zone: fields.zoneID, end: false)
                    endpoint(to, clock: fields.destinationText, zone: fields.destinationZoneID, end: true)
                }
                if size.isAccessibilitySize {
                    stacked
                } else {
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .center, spacing: 8) {
                            endpoint(from, clock: time, zone: fields.zoneID, end: false, inline: true)
                            connector
                            endpoint(to, clock: fields.destinationText, zone: fields.destinationZoneID, end: true, inline: true)
                        }
                        .frame(maxWidth: .infinity)
                        stacked
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    if let route = plan.itinerary?.route {
                        Text(route).font(.body.weight(.medium)).foregroundStyle(XiaStyle.ink)
                    }
                    Text(plan.departureSummary)
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(XiaStyle.secondary)
                }
            }
            if let details = plan.directions {
                Rectangle().fill(XiaStyle.hairline).frame(height: 0.5).accessibilityHidden(true)
                HStack(spacing: 8) {
                    Text(details)
                        .font(.subheadline.weight(.medium).monospacedDigit())
                        .foregroundStyle(XiaStyle.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    if opensDetail {
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.medium)).foregroundStyle(XiaStyle.secondary)
                            .accessibilityHidden(true)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .multilineTextAlignment(.leading)
        .accessibilityElement(children: .combine)
    }

    private var heading: some View {
        Text(plan.ticket.kind.label + " " + plan.ticket.service)
            .font(.subheadline.weight(.semibold).monospacedDigit())
            .foregroundStyle(XiaStyle.accent)
    }

    private var stamp: some View {
        Text(badge)
            .font(.caption.weight(.medium).monospacedDigit())
            .foregroundStyle(plan.departureAt == nil && plan.cancelledAt == nil ? XiaStyle.review : XiaStyle.secondary)
    }

    private var connector: some View {
        HStack(spacing: 5) {
            Capsule().fill(XiaStyle.hairline).frame(height: 1)
            Image(systemName: plan.ticket.kind == .rail ? "tram" : "airplane")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(XiaStyle.accent)
                .fixedSize()
            Capsule().fill(XiaStyle.hairline).frame(height: 1)
        }
        .frame(minWidth: 40, maxWidth: .infinity)
        .accessibilityHidden(true)
    }

    // The horizontal layout only wins when both local clocks and place names fit.
    // The stacked layout lets long station names wrap without shrinking either clock.
    private func endpoint(_ name: String, clock: String?, zone: String?, end: Bool, inline: Bool = false) -> some View {
        let trailing = end && inline
        return VStack(alignment: trailing ? .trailing : .leading, spacing: 3) {
            Text(inline ? name : (end ? "抵达 · " : "出发 · ") + name)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(XiaStyle.ink)
            if let clock {
                Text(clock)
                    .font(.title.weight(.semibold).monospacedDigit())
                    .foregroundStyle(XiaStyle.ink)
            }
            Text(clock == nil ? "抵达时间待识别" : zoneLabel(zone, end: end))
                .font(.caption)
                .foregroundStyle(XiaStyle.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .multilineTextAlignment(trailing ? .trailing : .leading)
        .fixedSize(horizontal: inline, vertical: true)
        .frame(maxWidth: inline ? nil : .infinity, alignment: .leading)
    }

    private func zoneLabel(_ zone: String?, end: Bool) -> String {
        var label = "票面时间"
        if zone == "Asia/Shanghai" { label = "北京时间" }
        else if zone == "Asia/Ho_Chi_Minh" { label = "越南当地时间" }
        else if let zone, let local = TimeZone(identifier: zone) {
            label = local.localizedName(for: .shortGeneric, locale: .current) ?? zone
        } else if !plan.automatic {
            label = "手机时间"
        }
        if end, let arrival = plan.destinationAt, let day = summary?.dayKey {
            let localDay = XiaTripFields.day(of: arrival, zone: zone)
            if localDay != day { label = String(localDay.suffix(5)) + " · " + label }
        }
        return label
    }
}
