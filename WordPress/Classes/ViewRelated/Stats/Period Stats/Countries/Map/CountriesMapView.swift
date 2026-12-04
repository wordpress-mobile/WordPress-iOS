import JetpackStats
import SwiftUI
import WordPressShared
import WordPressUI

class CountriesMapView: UIView, NibLoadable {
    private let map = UIHostingController(rootView: MapContent(data: [:]))
    private lazy var colors: [UIColor] = {
        CountriesMapView.mapColors()
    }()

    @IBOutlet private var minViewsCountLabel: UILabel! {
        didSet {
            decorate(minViewsCountLabel)
        }
    }
    @IBOutlet private var maxViewsCountLabel: UILabel! {
        didSet {
            decorate(maxViewsCountLabel)
        }
    }
    @IBOutlet private var gradientView: GradientView! {
        didSet {
            setGradientColors()
        }
    }

    @IBOutlet private var mapContainer: UIView! {
        didSet {
            map.view.backgroundColor = .clear
            map.view.translatesAutoresizingMaskIntoConstraints = false
            mapContainer.addSubview(map.view)
            mapContainer.pinSubviewToAllEdges(map.view)
        }
    }

    override func awakeFromNib() {
        super.awakeFromNib()
        backgroundColor = .secondarySystemGroupedBackground
        colors = CountriesMapView.mapColors()

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.updateColors()
        }
    }

    private func updateColors() {
        colors = CountriesMapView.mapColors()
        setGradientColors()
        gradientView.layoutIfNeeded()
    }

    func setData(_ countries: CountriesMap) {
        map.rootView = MapContent(data: countries.data.mapValues(\.intValue))
        minViewsCountLabel.text = String(countries.minViewsCount.abbreviatedString())
        maxViewsCountLabel.text = String(countries.maxViewsCount.abbreviatedString())
    }
}

/// The map in this cell has never responded to taps, so hit testing is off to keep
/// it from highlighting countries and to let touches scroll the table.
private struct MapContent: View {
    let data: [String: Int]

    var body: some View {
        let style = MapStyle(
            colorAxis: CountriesMapView.mapColors(),
            strokeColor: .secondarySystemGroupedBackground,
            fillColor: WPStyleGuide.Stats.mapBackground
        )
        InteractiveMapView(
            data: data,
            configuration: .init(lightStyle: style, darkStyle: style),
            selectedCountryCode: .constant(nil)
        )
        .allowsHitTesting(false)
    }
}

private extension CountriesMapView {
    func decorate(_ label: UILabel) {
        label.font = WPStyleGuide.fontForTextStyle(.footnote)
        label.textColor = UIAppColor.neutral(.shade70)
    }

    static func mapColors() -> [UIColor] {
        [UIAppColor.primary(.shade5), UIAppColor.primary]
    }

    func setGradientColors() {
        gradientView.fromColor = colors.first ?? .white
        gradientView.toColor = colors.last ?? .black
    }
}
