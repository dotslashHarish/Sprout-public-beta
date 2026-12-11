import SwiftUI
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// Store logos built into the app (StoreLogos/logo-<key>.png), matched by store name and, failing that, by the
/// bank's text (so "Health insurance" from Techniker shows TK, and cash at a Deutsche Bank ATM shows DB).
enum StoreLogos {
    private static let rules: [(String, String)] = [
        (#"^aldi s(ü|ue)d"#, "aldi-sued"), (#"\baldi\b"#, "aldi-nord"), (#"amazon|amzn"#, "amazon"), (#"\baok\b"#, "aok"),
        (#"^apple|apple\.com|itunes|icloud"#, "apple"), (#"germany ticket|deutsche bahn|\bdb vertrieb|db fernverkehr|bahn\.de"#, "bahn"),
        (#"burger king"#, "burgerking"), (#"decathlon"#, "decathlon"), (#"deichmann"#, "deichmann"), (#"ditsch"#, "ditsch"),
        (#"^dm$|\bdm[- ]drogerie|\bdm fil"#, "dm"), (#"edeka|marktkauf"#, "edeka"), (#"freenet"#, "freenet"), (#"galeria"#, "galeria"),
        (#"^h ?& ?m\b|hennes"#, "hm"), (#"ikea"#, "ikea"), (#"jysk"#, "jysk"), (#"kaufland"#, "kaufland"), (#"\blidl\b"#, "lidl"),
        (#"lieferando"#, "lieferando"), (#"mc ?donald"#, "mcdonalds"), (#"media ?markt"#, "mediamarkt"), (#"netflix"#, "netflix"),
        (#"\bnetto\b"#, "netto-online"), (#"^o2$|\bo2\b|telefonica"#, "o2online"), (#"paypal"#, "paypal"), (#"\bpenny\b"#, "penny"),
        (#"rossmann"#, "rossmann"),
        (#"\bsaturn\b"#, "saturn"), (#"snipes"#, "snipes"), (#"spotify"#, "spotify"), (#"starbucks"#, "starbucks"),
        (#"telekom"#, "telekom"), (#"tk ?maxx"#, "tkmaxx"), (#"\btk\b|techniker"#, "tk"), (#"\buber\b"#, "uber"),
        (#"vodafone"#, "vodafone"), (#"^wise\b|money added to wise|wise fee"#, "wise"),
        (#"openai|chatgpt"#, "openai"), (#"anthropic|claude\.ai|^claude$"#, "anthropic"),
        (#"deutsche bank"#, "db"),
        (#"apotheke|pharmacy"#, "apotheke"),   // the red "A" every German pharmacy uses
    ]
    private static let compiled = rules.compactMap { p, k in (try? NSRegularExpression(pattern: p, options: .caseInsensitive)).map { ($0, k) } }
    private static var cache: [String: PlatformImage?] = [:]

    #if os(iOS)
    typealias PlatformImage = UIImage
    #else
    typealias PlatformImage = NSImage
    #endif

    /// Store names that cover more than one company: the bank's text decides which logo.
    private static let ambiguous: Set<String> = []

    static func key(store: String, raw: String? = nil) -> String? {
        let order = ambiguous.contains(store) ? [raw ?? "", store] : [store, raw ?? ""]
        for text in order where !text.isEmpty {
            let r = NSRange(text.startIndex..., in: text)
            if let hit = compiled.first(where: { $0.0.firstMatch(in: text, range: r) != nil }) { return hit.1 }
        }
        return nil
    }

    static func image(store: String, raw: String? = nil) -> PlatformImage? {
        guard let k = key(store: store, raw: raw) else { return nil }
        if let c = cache[k] { return c }
        let img = Bundle.main.url(forResource: "logo-\(k)", withExtension: "png").flatMap { PlatformImage(contentsOfFile: $0.path) }
        cache[k] = img
        return img
    }
}

/// A store's logo on a white rounded tile; stores without a known logo show their category's icon instead.
struct StoreMark: View {
    let store: String
    var raw: String? = nil
    var category: String
    var size: CGFloat = 36
    var body: some View {
        if let img = StoreLogos.image(store: store, raw: raw) {
            logo(img)
                .frame(width: size, height: size)
                .background(.white, in: RoundedRectangle(cornerRadius: size * 0.28, style: .continuous))
                .clipShape(RoundedRectangle(cornerRadius: size * 0.28, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: size * 0.28, style: .continuous).strokeBorder(Color.black.opacity(0.06)))
                .accessibilityHidden(true)
        } else {
            CategoryIcon(category: category, size: size)
        }
    }

    @ViewBuilder func logo(_ img: StoreLogos.PlatformImage) -> some View {
        #if os(iOS)
        Image(uiImage: img).resizable().interpolation(.high).scaledToFit().padding(size * 0.12)
        #else
        Image(nsImage: img).resizable().interpolation(.high).scaledToFit().padding(size * 0.12)
        #endif
    }
}
