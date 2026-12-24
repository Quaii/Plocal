import SwiftUI
import UIKit

/// How the days of the week are written above the calendar.
enum WeekdayNames: String, CaseIterable {
    case letter, short
    static let key = "weekdayNames"

    /// For example M or Mon, in the language of the app.
    func name(of day: Date) -> String {
        self == .letter ? day.formatted(.inApp.weekday(.narrow)) : day.formatted(.inApp.weekday(.abbreviated)).trimmingCharacters(in: CharacterSet(charactersIn: "."))
    }
    /// A Monday, as an example.
    var example: String { name(of: Date(timeIntervalSince1970: 4 * 86_400 + 43_200)) }
}

struct CalendarDay: Identifiable { let id: Date, number: String, isInMonth: Bool }

/// A month in whole weeks. The first and last week are filled up with the days of the months beside it.
struct CalendarMonth {
    let start: Date, name: String, weeks: [[CalendarDay]]
    /// The weeks, with two more before and after them. The week view reaches into those.
    private let days: [CalendarDay]
    private let calendar: Calendar
    private static let extra = 14

    init(containing date: Date, in calendar: Calendar) {
        let whole = calendar.dateInterval(of: .month, for: date) ?? DateInterval(start: date, duration: 1)
        self.calendar = calendar
        start = whole.start
        name = whole.start.formatted(.inApp.month(.abbreviated))
        let first = calendar.dateInterval(of: .weekOfYear, for: whole.start)?.start ?? whole.start
        let count = min((calendar.dateComponents([.day], from: first, to: whole.end).day ?? 35) + 6, 42) / 7
        var numbers: [Int: String] = [:]
        days = (-Self.extra..<count * 7 + Self.extra).map { index in
            let day = calendar.date(byAdding: .day, value: index, to: first) ?? first, number = calendar.component(.day, from: day)
            let text = numbers[number] ?? day.formatted(.inApp.day()).filter(\.isNumber)
            numbers[number] = text
            return CalendarDay(id: day, number: text, isInMonth: whole.start <= day && day < whole.end)
        }
        weeks = (0..<count).map { [days] row in Array(days[Self.extra + row * 7..<Self.extra + row * 7 + 7]) }
    }

    /// Where a day lies. Days outside the month get rows before the first or after the last.
    func place(of day: Date) -> (row: Int, column: Int) {
        let index = calendar.dateComponents([.day], from: days[Self.extra].id, to: day).day ?? 0, row = Int((Double(index) / 7).rounded(.down))
        return (row, index - row * 7)
    }
    func row(of day: Date) -> Int { place(of: day).row }

    /// The days of a row. Columns before 0 and after 6 are the days of the weeks beside it.
    func days(row: Int, columns: ClosedRange<Int>) -> [CalendarDay] {
        columns.compactMap { column in
            let index = Self.extra + row * 7 + column
            return days.indices.contains(index) ? days[index] : nil
        }
    }
}

/// The seven days of the week view. Today is always the one in the middle, and other weeks follow in steps of seven days.
enum CalendarWindow {
    static func middle(of day: Date, today: Date, in calendar: Calendar) -> Date {
        let days = calendar.dateComponents([.day], from: today, to: day).day ?? 0
        return calendar.date(byAdding: .day, value: Int((Double(days + 3) / 7).rounded(.down)) * 7, to: today) ?? day
    }
}

/// Keeps the months that were worked out already, because a moving finger asks for them many times a second.
@MainActor private final class CalendarMonths {
    private var made: [Date: CalendarMonth] = [:]
    private var calendar = Calendar.current, language = AppLanguage.current

    func containing(_ date: Date) -> CalendarMonth {
        if calendar != .current || language != .current { made = [:]; calendar = .current; language = .current }
        let key = calendar.dateInterval(of: .month, for: date)?.start ?? date
        if let month = made[key] { return month }
        let month = CalendarMonth(containing: key, in: calendar)
        made[key] = month
        return month
    }

    func year(of date: Date) -> [CalendarMonth] {
        let first = calendar.dateInterval(of: .year, for: date)?.start ?? date
        return (0..<12).compactMap { calendar.date(byAdding: .month, value: $0, to: first) }.map(containing)
    }
}

/// The week around today. A finger pulls it open into the month, and further into the year, which shows only the months.
/// Only the All button folds the days away and shows all notes. No swipe does that, because it happened by accident.
/// Swiping sideways turns the page. A dot marks a day whose tasks aren't all done. The accent color means today, whichever day is picked. The picked day has a grey mark. Days to come stay grey and can't be picked.
struct HomeCalendar: View {
    /// The start of each day with open tasks, and the notes of each day.
    let unfinished: Set<Date>, notes: [Date: [Recording]]
    @Binding var selection: Date?
    let open: (Recording) -> Void

    @AppStorage(WeekdayNames.key) private var names = WeekdayNames.letter
    /// -1 shows all notes and no days, 0 the week, 1 the month and 2 the year. While a finger pulls it is anywhere between.
    @State private var level: CGFloat = 0
    /// The day whose week, month and year are shown.
    @State private var anchor = Calendar.current.startOfDay(for: .now)
    /// How far the page is pulled sideways.
    @State private var pull: CGFloat = 0
    /// The pages before and after are only there while one of them can be seen.
    @State private var showsNeighbours = false
    /// The day the page is turning to, when that isn't simply the next page.
    @State private var goal: Date?
    @State private var turning: Int?
    @State private var turns = 0
    /// Where the lower edge was when the finger came down. Nil during a sideways pull.
    @State private var grabbed: CGFloat?
    @State private var width: CGFloat = 1
    @State private var months = CalendarMonths()
    @Environment(\.layoutDirection) private var direction
    @Environment(\.accent) private var accent
    @ScaledMetric(relativeTo: .subheadline) private var weekdayHeight: CGFloat = 22
    @ScaledMetric(relativeTo: .subheadline) private var rowHeight: CGFloat = 38
    @ScaledMetric(relativeTo: .headline) private var titleHeight: CGFloat = 38

    private var calendar: Calendar { .current }
    private var today: Date { calendar.startOfDay(for: .now) }
    private var chosen: Date { selection ?? today }
    /// How much of the week, the month and the year is open, each from 0 to 1.
    private var showsAll: Bool { level < -0.5 }
    private var weekPart: CGFloat { min(max(level + 1, 0), 1) }
    private var monthPart: CGFloat { min(max(level, 0), 1) }
    private var yearPart: CGFloat { max(level - 1, 0) }
    /// The column of today in the month, and with it the middle of the week view.
    private var middle: Int { (calendar.component(.weekday, from: today) - calendar.firstWeekday + 7) % 7 }
    /// The columns that are there: the seven of the month and those the week view shows beside them.
    private var columns: ClosedRange<Int> { min(0, middle - 3)...max(6, middle + 3) }
    private var cellWidth: CGFloat { width / 7 }
    /// How far the columns are moved aside, so that today is in the middle of the week. The month has its usual columns.
    private var shift: CGFloat { side * CGFloat(3 - middle) * cellWidth * (1 - monthPart) }
    /// The left end of a row with all its columns.
    private var rowStart: CGFloat { CGFloat(side > 0 ? columns.lowerBound : 6 - columns.upperBound) * cellWidth }

    private func middle(of day: Date) -> Date { CalendarWindow.middle(of: day, today: today, in: calendar) }
    private func isSame(_ one: Date, _ other: Date, _ unit: Calendar.Component) -> Bool {
        unit == .weekOfYear ? middle(of: one) == middle(of: other) : calendar.isDate(one, equalTo: other, toGranularity: unit)
    }
    /// Pages lie from left to right, and the other way round in Arabic.
    private var side: CGFloat { direction == .rightToLeft ? -1 : 1 }
    private var unit: Calendar.Component { level < 0.5 ? .weekOfYear : level < 1.5 ? .month : .year }
    private var map: YearPlan { YearPlan(width: width, rowHeight: rowHeight, isMirrored: direction == .rightToLeft) }

    var body: some View {
        VStack(spacing: 0) {
            header
            VStack(spacing: 0) {
                VStack(spacing: 0) {
                    weekdays.frame(height: weekdayTop, alignment: .bottom).clipped().opacity(1 - yearPart * 2)
                    pages
                }
                .background(alignment: .topLeading) { marks }
            }
            // The days slide out from below the title, like a drawer.
            .frame(height: (weekdayTop + height) * weekPart, alignment: .bottom).clipped()
            .opacity(weekPart).allowsHitTesting(weekPart > 0.5).accessibilityHidden(weekPart < 0.5)
            handle
        }
        .background {
            CalendarPan { offset, isAtTop in
                if abs(offset.x) > abs(offset.y) { return level > -0.5 }
                return offset.y > 0 ? level < 2 && isAtTop : level > 0.01
            } began: { began($0, at: $1) } moved: { moved($0) } ended: { ended($0, speed: $1) }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = max($0, 1) }
        .haptic(.selection, trigger: selection)
        .haptic(.selection, trigger: Int(level.rounded()))
        .haptic(.selection, trigger: turns)
    }

    // MARK: Sizes

    private func mix(_ from: CGFloat, _ to: CGFloat, _ part: CGFloat) -> CGFloat { from + (to - from) * part }

    /// The size of something that differs between pages, following the finger from one page to the next.
    private func between(_ size: (Date) -> CGFloat) -> CGFloat {
        guard pull != 0 else { return size(anchor) }
        return mix(size(anchor), size(neighbour(pull * side < 0 ? 1 : -1)), min(abs(pull) / width, 1))
    }

    private func monthHeight(_ day: Date) -> CGFloat { rowHeight * CGFloat(months.containing(day).weeks.count) }
    private var height: CGFloat { mix(mix(rowHeight, between(monthHeight), monthPart), map.height, yearPart) }

    private var weekdayTop: CGFloat { weekdayHeight * (1 - yearPart) }

    /// Where the lower edge is when the days are folded away and when the week, the month and the year are open.
    private var stops: [CGFloat] {
        let week = titleHeight + weekdayHeight + rowHeight, month = week + monthHeight(anchor) - rowHeight
        // The year is hardly taller than a month, so the finger moves further than the edge does.
        return [titleHeight, week, month, month + max(map.height - monthHeight(anchor) - weekdayHeight, 150)]
    }
    private func edge(at level: CGFloat) -> CGFloat {
        let step = min(max(Int((level + 1).rounded(.down)), 0), 2)
        return mix(stops[step], stops[step + 1], level + 1 - CGFloat(step))
    }
    private func level(at edge: CGFloat) -> CGFloat {
        let stops = stops, edge = min(max(edge, stops[0]), stops[3]), step = edge < stops[1] ? 0 : edge < stops[2] ? 1 : 2
        return CGFloat(step - 1) + (edge - stops[step]) / (stops[step + 1] - stops[step])
    }

    // MARK: Moving

    private func began(_ offset: CGPoint, at point: CGPoint) {
        endTurn()
        if abs(offset.x) > abs(offset.y) { grabbed = nil; showsNeighbours = true; return }
        if level <= -1 { anchor = today }
        if level > 1.5 {
            // The month under the finger opens.
            let top = titleHeight, found = map.month(at: CGPoint(x: point.x, y: point.y - top))
            if offset.y < 0, let found { anchor = focus(in: months.year(of: anchor)[found].start, .month) }
        } else { anchor = focus(in: anchor, unit) }
        grabbed = edge(at: level)
    }

    private func moved(_ offset: CGPoint) {
        if let grabbed { level = max(level(at: grabbed + offset.y), lowest(from: grabbed)) } else { pull = min(max(offset.x, -width), width) }
    }

    private func ended(_ offset: CGPoint, speed: CGPoint) {
        guard let start = grabbed else {
            let far = offset.x + speed.x * 0.2
            if abs(far) > width / 3, far * offset.x > 0 { turn(far * side < 0 ? 1 : -1) } else { turn(0) }
            return
        }
        grabbed = nil
        let before = level(at: start).rounded(), now = level(at: start + offset.y), wanted = level(at: start + offset.y + speed.y * 0.15).rounded()
        // A flick opens one step. Going further takes a longer pull.
        show(max(min(max(wanted, min(before - 1, now.rounded(.down))), max(before + 1, now.rounded(.up))), lowest(from: start)))
    }

    /// A finger can't fold away the days, but it may let go of them again while it pulls them out.
    private func lowest(from edge: CGFloat) -> CGFloat { level(at: edge) < -0.5 ? -1 : 0 }

    private func show(_ next: CGFloat) {
        withAnimation(.fade) {
            level = min(max(next, -1), 2)
            // All notes are shown while the days are folded away, and those of one day while they are there.
            if level < 0 { selection = nil } else if selection == nil { selection = today }
        }
    }

    /// Opens the week around today.
    private func openWeek() { endTurn(); anchor = today; show(0) }

    /// The picked day if it is there, or else today, or else the middle of the week or the first day.
    private func focus(in day: Date, _ unit: Calendar.Component) -> Date {
        if let there = [selection, today].compactMap({ $0 }).first(where: { isSame($0, day, unit) }) { return there }
        return unit == .weekOfYear ? middle(of: day) : calendar.dateInterval(of: unit, for: day)?.start ?? day
    }

    private func neighbour(_ by: Int) -> Date {
        if let goal { return goal }
        let start = unit == .weekOfYear ? middle(of: anchor) : calendar.dateInterval(of: unit, for: anchor)?.start ?? anchor
        return focus(in: calendar.date(byAdding: unit, value: by, to: start) ?? anchor, unit)
    }

    /// Slides to the page before (-1) or after (1), or back to where it was (0).
    private func turn(_ by: Int) {
        turning = by
        let mine = UUID()
        turnID = mine
        withAnimation(.fade, completionCriteria: .logicallyComplete) { pull = CGFloat(-by) * side * width } completion: { if turnID == mine { endTurn() } }
        if by != 0 { turns += 1 }
    }
    @State private var turnID = UUID()

    /// Makes the page that slid in the current one. Nothing on the screen changes by this.
    private func endTurn() {
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) {
            if let turning, turning != 0 { anchor = neighbour(turning) }
            turning = nil; goal = nil; pull = 0; showsNeighbours = false
        }
    }

    private func go(to day: Date) {
        endTurn()
        guard !isSame(day, anchor, unit) else { anchor = day; return }
        goal = day
        showsNeighbours = true
        // The new page has to be in its place before it can slide in.
        DispatchQueue.main.async { if goal == day { turn(day > anchor ? 1 : -1) } }
    }

    /// There can't be notes yet. A note from a recorder whose clock was wrong still makes its day open.
    private func isLocked(_ day: Date) -> Bool { day > today && notes[day] == nil }

    private func pick(_ day: CalendarDay) {
        guard !isLocked(day.id) else { return }
        withAnimation(.quick) { selection = day.id }
        if !day.isInMonth, unit == .month { go(to: day.id) }
    }

    private func zoom(into month: Date) {
        endTurn()
        anchor = focus(in: month, .month)
        DispatchQueue.main.async { show(1) }
    }

    // MARK: Parts

    /// The day that names the page covering most of the calendar. A week can lie in two months, and then the picked day decides.
    private var shownDay: Date { focus(in: abs(pull) > width / 2 ? neighbour(pull * side < 0 ? 1 : -1) : anchor, unit) }

    private var header: some View {
        let year = calendar.component(.year, from: shownDay)
        return ZStack {
            HStack {
                let title = showsAll ? tr("Everything") : shownDay.formatted(.inApp.month(.wide).year())
                Text(title).font(.headline).lineLimit(1).minimumScaleFactor(0.7).contentTransition(.opacity).animation(.fade, value: title)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 4)
                AllButton(isOn: showsAll) { if showsAll { openWeek() } else { endTurn(); show(-1) } }.frame(height: titleHeight).padding(.trailing, 10)
            }
            .padding(.leading, 10).opacity(1 - yearPart * 2.5).allowsHitTesting(yearPart < 0.5).accessibilityHidden(yearPart > 0.5)
            HStack(spacing: 26) {
                ForEach([year - 1, year, year + 1], id: \.self) { number in
                    let date = calendar.date(byAdding: .year, value: number - calendar.component(.year, from: anchor), to: anchor) ?? anchor
                    Button { if number != year { go(to: focus(in: date, .year)) } } label: {
                        Text(date.formatted(.inApp.year())).font(.headline).monospacedDigit().foregroundStyle(number == year ? .primary : .tertiary)
                            .frame(minWidth: 56, maxHeight: .infinity).contentShape(.rect)
                    }
                    .accessibilityAddTraits(number == year ? .isSelected : [])
                }
            }
            .animation(.fade, value: year)
            .opacity(yearPart * 2.5 - 1.5).allowsHitTesting(yearPart > 0.5).accessibilityHidden(yearPart < 0.5)
        }
        .buttonStyle(.plain).frame(height: titleHeight)
    }

    private var weekdays: some View {
        HStack(spacing: 0) {
            ForEach(Array(months.containing(anchor).days(row: 0, columns: columns).enumerated()), id: \.offset) { _, day in
                Text(names.name(of: day.id)).lineLimit(1).minimumScaleFactor(0.6).frame(width: cellWidth)
            }
        }
        .font(.caption.weight(.medium)).foregroundStyle(.secondary).frame(height: weekdayHeight)
        .environment(\.layoutDirection, direction)
        .offset(x: rowStart + shift)
        .frame(width: width, alignment: .topLeading).environment(\.layoutDirection, .leftToRight)
        .accessibilityHidden(true)
    }

    /// The marks behind the chosen day on every page.
    private var marks: some View {
        ZStack(alignment: .topLeading) {
            ForEach(places, id: \.self) { place in mark(on: place == 0 ? anchor : neighbour(place)).offset(x: CGFloat(place) * side * width + pull) }
        }
        .frame(width: width, height: weekdayTop + height, alignment: .topLeading).clipped()
        // Lighter while no day is picked and it only shows where today is.
        .compositingGroup().opacity(selection == nil ? 0.07 : 0.14)
        .environment(\.layoutDirection, .leftToRight).allowsHitTesting(false).accessibilityHidden(true)
    }

    /// In the week the mark reaches up behind the name of its day. It is one shape, so it moves as one.
    /// The month has a mark of its own, because a day at the edge of the week view lies in another row there.
    private func mark(on day: Date) -> some View {
        let month = months.containing(day), row = month.row(of: middle(of: day)), there = month.place(of: chosen), corner = map.corner(calendar.component(.month, from: day) - 1)
        let column = there.column + (there.row - row) * 7
        return ZStack(alignment: .topLeading) {
            if abs(column - middle) <= 3 {
                RoundedRectangle(cornerRadius: 10).padding(2 * monthPart).frame(width: cellWidth, height: rowHeight + weekdayHeight * (1 - monthPart))
                    .offset(x: left(of: column), y: CGFloat(row) * rowHeight - weekdayHeight * (1 - monthPart)).opacity(min((1 - monthPart) * 4, 1))
            }
            if month.weeks.indices.contains(there.row) {
                RoundedRectangle(cornerRadius: 10).padding(2 * monthPart).frame(width: cellWidth, height: rowHeight)
                    .offset(x: left(of: there.column), y: CGFloat(there.row) * rowHeight).opacity(min(monthPart * 4, 1))
            }
        }
        .frame(width: width, height: rowHeight * CGFloat(month.weeks.count), alignment: .topLeading)
        .opacity(1 - yearPart * 1.8)
        .scaleEffect(mix(1, map.scale, yearPart), anchor: .topLeading)
        .offset(x: corner.x * yearPart + shift, y: weekdayTop + corner.y * yearPart - CGFloat(row) * rowHeight * (1 - monthPart))
        .frame(width: width, height: weekdayTop + height, alignment: .topLeading).clipped()
    }

    private func left(of column: Int) -> CGFloat { CGFloat(side > 0 ? column : 6 - column) * cellWidth }

    private var places: [Int] { showsNeighbours ? [-1, 0, 1] : [0] }

    private var pages: some View {
        ZStack(alignment: .topLeading) {
            ForEach(places, id: \.self) { place in page(place == 0 ? anchor : neighbour(place), at: place).accessibilityHidden(place != 0) }
        }
        .frame(width: width, height: height, alignment: .topLeading).clipped().contentShape(.rect)
        // Positions here are counted from the left in every language.
        .environment(\.layoutDirection, .leftToRight)
    }

    /// The month, which slides out from behind its week and then shrinks into its place in the year.
    private func page(_ day: Date, at place: Int) -> some View {
        let month = months.containing(day), index = calendar.component(.month, from: day) - 1, corner = map.corner(index)
        let row = month.row(of: middle(of: day))
        return ZStack(alignment: .topLeading) {
            YearMonths(months: months.year(of: day), current: index, today: today, used: Set(notes.keys.map { months.containing($0).start }), unfinished: Set(unfinished.map { months.containing($0).start }), plan: map, part: yearPart)
                .frame(width: width, height: map.height)
                .onTapGesture { point in if let found = map.month(at: point) { zoom(into: months.year(of: day)[found].start) } }
                .allowsHitTesting(yearPart > 0.5)
                .accessibilityChildren { if yearPart > 0.5 { ForEach(months.year(of: day), id: \.start) { month in Button(month.start.formatted(.inApp.month(.wide).year())) { zoom(into: month.start) } } } }
                .accessibilityHidden(yearPart < 0.5)
            grid(month, week: row)
                .frame(width: width, alignment: .topLeading)
                .opacity(1 - yearPart * 1.8)
                .scaleEffect(mix(1, map.scale, yearPart), anchor: .topLeading)
                .offset(x: corner.x * yearPart + shift, y: corner.y * yearPart - CGFloat(row) * rowHeight * (1 - monthPart))
                .allowsHitTesting(yearPart < 0.5).accessibilityHidden(yearPart > 0.5)
        }
        // Each page is cut off by itself, because its rows are longer than the page.
        .frame(width: width, height: height, alignment: .topLeading).clipped()
        .offset(x: CGFloat(place) * side * width + pull)
    }

    /// The rows of the month, and the one of the week view if that lies before or after them.
    private func grid(_ month: CalendarMonth, week: Int) -> some View {
        let isWeek = level < 0.5, count = month.weeks.count
        return ZStack(alignment: .topLeading) {
            ForEach(Array(min(0, week)...max(count - 1, week)), id: \.self) { row in
                HStack(spacing: 0) {
                    ForEach(Array(zip(columns, month.days(row: row, columns: columns))), id: \.0) { column, day in
                        // Cutting something off only hides it, so what can't be seen must not take touches either.
                        let isThere = isWeek ? row == week && abs(column - middle) <= 3 : (0...6).contains(column) && (0..<count).contains(row)
                        cell(day).allowsHitTesting(isThere).accessibilityHidden(!isThere)
                            .opacity(yearPart > 0 && !((0...6).contains(column) && (0..<count).contains(row)) ? 0 : 1)
                    }
                }
                .environment(\.layoutDirection, direction)
                .offset(x: rowStart, y: CGFloat(row) * rowHeight)
            }
        }
        .environment(\.layoutDirection, .leftToRight)
        .frame(height: rowHeight * CGFloat(count), alignment: .topLeading)
    }

    @ViewBuilder private func cell(_ day: CalendarDay) -> some View {
        let there = notes[day.id] ?? [], isToday = day.id == today, isOpen = unfinished.contains(day.id), isFuture = day.id > today
        let view = Text(day.number).font(.subheadline.weight(isToday ? .bold : .medium)).monospacedDigit()
            .foregroundStyle(isToday ? accent ?? .primary : day.id == chosen || !there.isEmpty ? .primary : .secondary)
            .opacity(day.isInMonth ? (isFuture ? 0.55 : 1) : mix(isFuture ? 0.55 : 1, 0.35, monthPart))
            // It hangs on the number, so it can't cover the name of the day.
            .overlay(alignment: .topTrailing) { if isOpen { Circle().fill(accent ?? .plain).frame(width: 6, height: 6).offset(x: 7, y: -1) } }
            .frame(width: cellWidth, height: rowHeight)
            .contentShape(.rect)
            .onTapGesture { pick(day) }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(day.id.formatted(.inApp.weekday(.wide).day().month(.wide).year()))
            .accessibilityValue([there.isEmpty ? tr("No notes") : tr("Has notes"), isOpen ? tr("open tasks") : nil].compactMap { $0 }.joined(separator: ", "))
            .accessibilityAddTraits(isLocked(day.id) ? [] : selection == day.id ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { pick(day) }
        if there.isEmpty { view } else {
            view.contextMenu {
                Section(day.id.formatted(.inApp.weekday(.wide).day().month(.wide))) {
                    ForEach(there.prefix(8), id: \.key) { note in Button { open(note) } label: { Text(note.title); Text(note.date.formatted(.inApp.hour().minute())) } }
                }
            }
        }
    }

    private var handle: some View {
        Capsule().fill(Color.primary.opacity(0.22)).frame(width: 36, height: 5).frame(maxWidth: .infinity).frame(height: 20).contentShape(.rect)
            .onTapGesture { if level < -0.5 { openWeek() } }
            .accessibilityElement().accessibilityLabel("Calendar")
            .accessibilityValue(level < -0.5 ? tr("Closed") : level < 0.5 ? tr("Week") : level < 1.5 ? tr("Month") : tr("Year"))
            .accessibilityAdjustableAction { step in
                if level < -0.5 { if step == .increment { openWeek() }; return }
                endTurn(); anchor = focus(in: anchor, unit); show(max(level.rounded() + (step == .increment ? 1 : -1), 0)) }
            .accessibilityAction(named: "Earlier") { go(to: neighbour(-1)) }
            .accessibilityAction(named: "Later") { go(to: neighbour(1)) }
    }
}

/// Where the twelve months lie in the year. The open month shrinks into the middle of its field.
private struct YearPlan {
    let width: CGFloat, rowHeight: CGFloat, isMirrored: Bool

    var fieldHeight: CGFloat { rowHeight * 1.5 }
    var height: CGFloat { fieldHeight * 4 }
    var scale: CGFloat { max(min(fieldHeight / (rowHeight * 6), 1 / 3), 0.01) }

    func field(_ month: Int) -> CGRect {
        let column = isMirrored ? 2 - month % 3 : month % 3
        return CGRect(x: CGFloat(column) * width / 3, y: CGFloat(month / 3) * fieldHeight, width: width / 3, height: fieldHeight)
    }

    /// The upper left corner of the shrunken month.
    func corner(_ month: Int) -> CGPoint {
        let field = field(month)
        return CGPoint(x: field.midX - width * scale / 2, y: field.midY - rowHeight * 3 * scale)
    }

    func month(at point: CGPoint) -> Int? { (0..<12).first { field($0).contains(point) } }
}

/// The names of the twelve months. They start as large as the open month and shrink together with it.
private struct YearMonths: View, Animatable {
    let months: [CalendarMonth], current: Int, today: Date
    /// The months with notes, and those with open tasks.
    let used: Set<Date>, unfinished: Set<Date>
    let plan: YearPlan
    @Environment(\.accent) private var accent
    /// 0 is as large as the month, 1 is the whole year.
    var part: CGFloat
    var animatableData: CGFloat { get { part } set { part = newValue } }

    var body: some View {
        Canvas { context, _ in
            guard part > 0.02 else { return }
            let start = plan.corner(current), zoom = 1 / plan.scale + (1 - 1 / plan.scale) * part
            context.opacity = min(max(part * 1.6 - 0.4, 0), 1)
            context.translateBy(x: start.x * part, y: start.y * part)
            context.scaleBy(x: zoom, y: zoom)
            context.translateBy(x: -start.x, y: -start.y)
            for (index, month) in months.enumerated() {
                let field = plan.field(index), isNow = Calendar.current.isDate(month.start, equalTo: today, toGranularity: .month), isUsed = used.contains(month.start)
                if isNow { context.fill(Path(roundedRect: field.insetBy(dx: 3, dy: 3), cornerRadius: 10), with: .color(.primary.opacity(0.14))) }
                let name = context.resolve(Text(month.name).font(.subheadline.weight(isNow ? .bold : .medium)).foregroundStyle(isNow ? accent ?? .primary : .primary.opacity(isUsed ? 1 : month.start > today ? 0.35 : 0.6)))
                context.draw(name, at: CGPoint(x: field.midX, y: field.midY))
                if unfinished.contains(month.start) {
                    let size = name.measure(in: field.size), x = field.midX + (plan.isMirrored ? -1 : 1) * (size.width / 2 + 6)
                    context.fill(Path(ellipseIn: CGRect(x: x - 3, y: field.midY - size.height / 2 - 1, width: 6, height: 6)), with: .color(accent ?? .plain))
                }
            }
        }
    }
}

/// Follows a finger on the calendar. UIKit's gesture is used because the page's own scrolling waits for it, so the two never pull against each other.
private struct CalendarPan: UIViewRepresentable {
    let accepts: (_ direction: CGPoint, _ isAtTop: Bool) -> Bool
    let began: (_ direction: CGPoint, _ point: CGPoint) -> Void
    let moved: (CGPoint) -> Void
    let ended: (_ offset: CGPoint, _ speed: CGPoint) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIView(context: Context) -> Area {
        let view = Area()
        view.isUserInteractionEnabled = false
        view.entered = { [weak coordinator = context.coordinator, weak view] in coordinator?.listen(for: view) }
        return view
    }
    func updateUIView(_ view: Area, context: Context) { context.coordinator.pan = self }
    static func dismantleUIView(_ view: Area, coordinator: Coordinator) { coordinator.listen(for: nil) }

    final class Area: UIView {
        var entered: () -> Void = {}
        override func didMoveToWindow() { super.didMoveToWindow(); entered() }
    }

    @MainActor final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var pan: CalendarPan
        private let gesture = UIPanGestureRecognizer()
        private weak var area: Area?
        private weak var page: UIScrollView?

        init(_ pan: CalendarPan) {
            self.pan = pan
            super.init()
            gesture.addTarget(self, action: #selector(move))
            gesture.delegate = self
            gesture.maximumNumberOfTouches = 1
        }

        func listen(for area: Area?) {
            gesture.view?.removeGestureRecognizer(gesture)
            self.area = area
            page = sequence(first: area as UIView?, next: { $0?.superview }).compactMap { $0 as? UIScrollView }.first
            page?.addGestureRecognizer(gesture)
        }

        @objc private func move() {
            guard let area else { return }
            let offset = gesture.translation(in: area)
            switch gesture.state {
            case .began: pan.began(gesture.velocity(in: area), gesture.location(in: area)); gesture.setTranslation(.zero, in: area)
            case .changed: pan.moved(offset)
            case .ended: pan.ended(offset, gesture.velocity(in: area))
            case .cancelled, .failed: pan.ended(offset, .zero)
            default: break
            }
        }

        func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard let area else { return false }
            // A little larger than it looks, because the handle alone is small.
            return area.bounds.insetBy(dx: 0, dy: -12).contains(touch.location(in: area))
        }

        func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
            guard let page else { return false }
            return pan.accepts(self.gesture.velocity(in: page), page.contentOffset.y <= 4 - page.adjustedContentInset.top)
        }

        /// The page scrolls only when the calendar doesn't want the finger.
        func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool { other === page?.panGestureRecognizer }
    }
}

/// Shows everything. It is filled while that is the case, and only text otherwise.
struct AllButton: View {
    let isOn: Bool
    let action: () -> Void
    @Environment(\.accent) private var accent

    var body: some View {
        Button(action: action) {
            ZStack {
                // Both are there, so the text changes its colour together with the pill behind it.
                Text("All").foregroundStyle(.primary).opacity(isOn ? 0 : 1)
                Text("All").onAccent().opacity(isOn ? 1 : 0)
            }
            .font(.footnote.weight(.semibold)).lineLimit(1).fixedSize()
            .padding(.horizontal, 13).frame(height: 27).background((accent ?? .primary).opacity(isOn ? 1 : 0), in: .capsule).padding(.vertical, 6).contentShape(.rect)
            .animation(.fade, value: isOn)
        }
        .buttonStyle(.plain).accessibilityElement(children: .ignore).accessibilityLabel("All notes").accessibilityAddTraits(isOn ? [.isButton, .isSelected] : .isButton).accessibilityAction(.default, action)
    }
}
