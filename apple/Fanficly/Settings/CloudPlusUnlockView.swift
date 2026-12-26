import StoreKit
import SwiftUI

/// The Fanficly Cloud+ unlock sheet: the app's icons on a shelf, what Cloud+
/// adds, the plans with the App Store's prices, and the terms App Review asks
/// for. Opened from App Color & Icon (its Cloud+ row and a locked icon). It
/// closes itself once Cloud+ unlocks, however that happens.
struct CloudPlusUnlockView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.purchase) private var purchase
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var selectedID = CloudPlus.yearlyID
    @State private var subscribing = false
    @ScaledMetric(relativeTo: .body) private var closeSize = 36

    private let cloudPlus = CloudPlusStore.shared

    private var plans: [CloudPlusPlan] { cloudPlus.plans }
    private var selected: CloudPlusPlan? { plans.first { $0.id == selectedID } ?? plans.first }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                Text("Fanficly Cloud+")
                    .font(.headline)
                    .foregroundStyle(.white.opacity(0.8))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 64)
                    .padding(.bottom, 4)
                Text("Make Fanficly yours.")
                    .font(.largeTitle.weight(.heavy))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.bottom, 28)
                    .accessibilityAddTraits(.isHeader)
                CloudPlusIconShelf()
                    .padding(.bottom, 28)
                features
                    .padding(.bottom, 24)
                planPicker
                buyButton
                    .padding(.top, 14)
                terms
                    .padding(.top, 14)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
        .background { CloudPlusStarryBackground().ignoresSafeArea() }
        .overlay(alignment: .topTrailing) { closeButton }
        .environment(\.colorScheme, .dark)
        .tint(CloudPlusUnlockView.accent)
        .task { await cloudPlus.loadProducts() }
        .onChange(of: cloudPlus.isUnlocked) { _, unlocked in
            if unlocked { dismiss() }
        }
        .alert(
            "Fanficly Cloud+",
            isPresented: Binding(get: { cloudPlus.notice != nil }, set: { if !$0 { cloudPlus.notice = nil } })
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(cloudPlus.notice ?? "")
        }
    }

    /// Purple's dark-mode accent, the sheet's one accent whatever color the app has.
    static let accent = Color(uiColor: UIColor(hex: ColorTheme.purple.darkHex))
    static let onAccent = Color(uiColor: UIColor(hex: ColorTheme.purple.onAccentDarkHex))

    private var closeButton: some View {
        Button {
            dismiss()
        } label: {
            Image(systemName: "xmark")
                .font(.body.weight(.bold))
                .foregroundStyle(.white)
                .frame(width: closeSize, height: closeSize)
                .background(.white.opacity(0.16), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .padding(16)
        .accessibilityLabel(Text("Close"))
        .keyboardShortcut(.cancelAction)
    }

    // MARK: Features

    private var features: some View {
        VStack(spacing: 0) {
            ForEach(Array(CloudPlus.features.enumerated()), id: \.element.id) { index, feature in
                CloudPlusFeatureRow(feature: feature, showsDivider: index > 0)
            }
        }
        .padding(.vertical, 4)
        .background(Color(white: 0.11).opacity(0.92), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    // MARK: Plans

    @ViewBuilder
    private var planPicker: some View {
        if !plans.isEmpty {
            let layout = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(spacing: 10))
                : AnyLayout(HStackLayout(spacing: 10))
            layout {
                ForEach(plans) { plan in
                    planCard(plan)
                }
            }
        } else if cloudPlus.productUnavailable {
            Text("The App Store can't be reached right now. Try again later.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
        } else {
            ProgressView()
                .frame(maxWidth: .infinity)
                .padding(.vertical, 18)
                .accessibilityLabel(Text("Loading plans"))
        }
    }

    private func planCard(_ plan: CloudPlusPlan) -> some View {
        let isSelected = plan.id == selected?.id
        return Button {
            selectedID = plan.id
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(plan.name)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
                Text(plan.priceLabel)
                    .font(.title3.weight(.bold))
                    .foregroundStyle(.white)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(isSelected ? Self.accent.opacity(0.18) : .white.opacity(0.06))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(isSelected ? Self.accent : .white.opacity(0.12), lineWidth: 1.5)
            )
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("\(String(localized: plan.name)), \(plan.priceLabel)"))
        .accessibilityInputLabels([Text(plan.name)])
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var buyButton: some View {
        Button {
            guard let plan = selected else { return }
            Task { await subscribe(plan) }
        } label: {
            ViewThatFits(in: .horizontal) {
                HStack {
                    Text("Get Cloud+")
                    Spacer(minLength: 12)
                    buyPrice
                }
                VStack(spacing: 2) {
                    Text("Get Cloud+")
                    buyPrice
                }
                .frame(maxWidth: .infinity)
            }
            .font(.title3.weight(.bold))
            .foregroundStyle(Self.onAccent)
            .padding(.horizontal, 24)
            .padding(.vertical, 8)
            .frame(minHeight: 56)
            .background(Self.accent, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(selected == nil || cloudPlus.isBusy)
        .opacity(selected == nil ? 0.5 : 1)
        .accessibilityLabel(selected.map { Text("Get Cloud+, \($0.priceLabel)") } ?? Text("Get Cloud+"))
        .accessibilityInputLabels([Text("Get Cloud+"), Text("Subscribe")])
        .accessibilityIdentifier("cloudPlus.buy")
    }

    @ViewBuilder
    private var buyPrice: some View {
        if subscribing {
            ProgressView().tint(Self.onAccent)
        } else if let selected {
            Text(selected.priceLabel)
                .font(.body.weight(.semibold))
        }
    }

    private func subscribe(_ plan: CloudPlusPlan) async {
        guard let product = cloudPlus.product(for: plan) else { return }
        subscribing = true
        defer { subscribing = false }
        _ = await cloudPlus.buy(product, with: purchase)
    }

    // MARK: Terms

    private var terms: some View {
        VStack(spacing: 10) {
            if let selected {
                Text(selected.renewalTerms)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ViewThatFits {
                HStack(spacing: 20) { termsLinks }
                VStack(spacing: 10) { termsLinks }
            }
            .font(.footnote.weight(.medium))
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private var termsLinks: some View {
        Button("Restore Purchases") {
            Task { await cloudPlus.restore() }
        }
        .disabled(cloudPlus.isBusy)
        Link("Terms of Use", destination: CloudPlus.termsURL)
            .accessibilityIdentifier("cloudPlus.terms")
        Link("Privacy Policy", destination: CloudPlus.privacyURL)
            .accessibilityIdentifier("cloudPlus.privacy")
    }
}

/// One line of the feature card: a tinted symbol, what Cloud+ adds, and a check.
private struct CloudPlusFeatureRow: View {
    let feature: CloudPlusFeature
    let showsDivider: Bool
    @ScaledMetric(relativeTo: .body) private var badgeSize = 40

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: feature.symbol)
                .font(.body.weight(.semibold))
                .foregroundStyle(feature.tint)
                .frame(width: badgeSize, height: badgeSize)
                .background(feature.tint.opacity(0.2), in: Circle())
                .accessibilityHidden(true)
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(feature.title)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.white)
                    Text(feature.detail)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "checkmark")
                    .font(.body.weight(.bold))
                    .foregroundStyle(Color(uiColor: UIColor(hex: 0x5FD38D)))
                    .accessibilityHidden(true)
            }
            .padding(.vertical, 13)
            .overlay(alignment: .top) {
                if showsDivider {
                    Rectangle().fill(.white.opacity(0.1)).frame(height: 0.5)
                }
            }
        }
        .padding(.horizontal, 16)
        .accessibilityElement(children: .combine)
    }
}

/// The hero: two of each group's icons on a shelf, with a ruler under it.
private struct CloudPlusIconShelf: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private struct Shelf: Identifiable {
        let id: AppIconOption.Group
        let title: LocalizedStringResource
        let icons: [AppIconOption]
        let large: AppIconOption
    }

    private let shelves = [
        Shelf(id: .colors, title: "Colors", icons: [.ao3Red, .blue], large: .blue),
        Shelf(id: .cutesy, title: "Cute", icons: [.cherryBlossom, .spellbook], large: .cherryBlossom),
        Shelf(id: .incognito, title: "Incognito", icons: [.memo, .moon], large: .moon),
    ]

    var body: some View {
        VStack(spacing: 10) {
            HStack(alignment: .bottom) {
                ForEach(shelves) { shelf in
                    VStack(spacing: 10) {
                        HStack(alignment: .bottom, spacing: 8) {
                            ForEach(shelf.icons, id: \.self) { icon in
                                iconImage(icon, size: icon == shelf.large ? 52 : 42)
                            }
                        }
                        Text(shelf.title)
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            ruler
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("App icons: colors, cute and incognito"))
    }

    private func iconImage(_ icon: AppIconOption, size: CGFloat) -> some View {
        Image(icon.previewImageName)
            .resizable()
            .interpolation(.high)
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.225, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: size * 0.225, style: .continuous)
                    .strokeBorder(.white.opacity(0.15), lineWidth: 0.5)
            )
            .shadow(color: .black.opacity(0.45), radius: 9, y: 8)
    }

    /// A tick ruler whose long marks sit under each shelf, like a timeline.
    private var ruler: some View {
        let count = shelves.count
        return Canvas { context, size in
            let first = size.width / CGFloat(count * 2)
            let last = size.width - first
            let steps = 30
            for step in 0...steps {
                let x = first + (last - first) * CGFloat(step) / CGFloat(steps)
                let major = step % (steps / (count - 1)) == 0
                let height: CGFloat = major ? 16 : 7
                let width: CGFloat = major ? 3 : 2
                let rect = CGRect(x: x - width / 2, y: size.height - height, width: width, height: height)
                context.fill(Path(roundedRect: rect, cornerRadius: width / 2),
                             with: .color(.white.opacity(major ? 1 : 0.35)))
            }
        }
        .frame(height: 16)
        .accessibilityHidden(true)
    }
}

/// Purple's night sky: a glow up top, fading to near black, with stars.
private struct CloudPlusStarryBackground: View {
    var body: some View {
        ZStack {
            Color(uiColor: UIColor(hex: 0x0B0A1A))
            RadialGradient(
                colors: [Color(uiColor: UIColor(hex: ColorTheme.purple.lightHex)),
                         Color(uiColor: UIColor(hex: 0x1D1650)),
                         Color(uiColor: UIColor(hex: 0x0B0A1A)).opacity(0)],
                center: UnitPoint(x: 0.8, y: 0),
                startRadius: 0,
                endRadius: 520
            )
            Canvas { context, size in
                var generator = SeededGenerator(seed: 7)
                let height = min(size.height, 420)
                for _ in 0..<70 {
                    let x = CGFloat.random(in: 0...size.width, using: &generator)
                    let y = CGFloat.random(in: 0...height, using: &generator)
                    let radius = CGFloat.random(in: 0.3...1.6, using: &generator)
                    let opacity = Double.random(in: 0.25...0.85, using: &generator)
                    context.fill(Path(ellipseIn: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2)),
                                 with: .color(.white.opacity(opacity)))
                }
            }
        }
        .accessibilityHidden(true)
    }

    /// The same stars every time the sheet opens.
    private struct SeededGenerator: RandomNumberGenerator {
        var state: UInt64
        init(seed: UInt64) { state = seed }
        mutating func next() -> UInt64 {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return state
        }
    }
}

#Preview {
    Color.black.sheet(isPresented: .constant(true)) {
        CloudPlusUnlockView()
    }
}
