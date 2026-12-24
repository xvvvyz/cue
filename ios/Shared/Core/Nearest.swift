import Foundation

extension Sequence {
    /// The one whose number is the closest to another, such as the point of a chart to a finger.
    func nearest(_ target: Double, _ number: (Element) -> Double) -> Element? {
        var best: (element: Element, away: Double)?
        for element in self {
            let away = abs(number(element) - target)
            if away < best?.away ?? .infinity { best = (element, away) }
        }
        return best?.element
    }
}
