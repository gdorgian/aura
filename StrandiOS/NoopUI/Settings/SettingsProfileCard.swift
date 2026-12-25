import Foundation
import SwiftUI
import StrandDesign

/// Profile at the top of Settings: photo or initials,
/// name, and age and sex once the wearer confirmed them. A tap raises the Profile sheet. The hub puts it in the
/// same Settings card as the Devices row under it. A view of its own, so a profile edit redraws only this row.
struct NoopSettingsProfileCard: View {
    let open: () -> Void
    @Environment(ProfileStore.self) private var profile
    /// The same gate Energy and the Profile sheet use: until confirmed, the starting values are not the wearer's.
    @AppStorage("noop.energy.profileConfirmed") private var confirmed = false

    var body: some View {
        let name = profile.displayName
        let line = detailLine(named: name != nil)
        Button(action: open) {
            HStack(spacing: NoopSettingsRow.spacing) {
                NoopProfileAvatar(size: 52)
                VStack(alignment: .leading, spacing: NoopSpace.xxs) {
                    Text(name ?? String(localized: "Profile"))
                        .font(.body.weight(.medium))
                        .foregroundStyle(.white)
                        .lineLimit(1).minimumScaleFactor(0.85)
                    Text(line)
                        .font(.subheadline)
                        .foregroundStyle(NoopSettingsColor.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: NoopSpace.xs)
                NoopChevron()
            }
            .padding(.vertical, NoopSpace.s)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(NoopSettingsRowPressStyle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel([String(localized: "Profile"), name, line].compactMap { $0 }.joined(separator: ". "))
        .accessibilityHint("Opens your photo, name, date of birth and sex")
    }

    /// "34 · Female" once confirmed; until then, what is still missing.
    private func detailLine(named: Bool) -> String {
        guard confirmed else {
            return named ? String(localized: "Add your birth date and sex") : String(localized: "Add your name and birth date")
        }
        let sex: String = switch profile.sex {
        case "male": String(localized: "Male")
        case "female": String(localized: "Female")
        default: String(localized: "Other")
        }
        return String(localized: "\(profile.age) years · \(sex)")
    }
}

/// The wearer's photo, else the initials of their name, else a person, on the grey Settings uses for a contact
/// without a photo. The Settings card and the Profile sheet draw this one. The photo is decoded when it changes,
/// not in a body.
struct NoopProfileAvatar: View {
    let size: CGFloat
    @Environment(ProfileStore.self) private var profile
    @State private var photo: Image?

    /// The sheet's large photo takes the large initials.
    private var textSize: CGFloat { size > 80 ? NoopType.title1 : NoopType.subhead }

    var body: some View {
        ZStack {
            Circle().fill(NoopSettingsColor.selected)
            if let photo {
                photo.resizable().scaledToFill()
            } else if let initials = NoopYouRecord.initials(profile.displayName) {
                Text(initials)
                    .font(NoopHTMLFont.outfit(textSize, weight: .medium))
                    .foregroundStyle(.white)
            } else {
                Image(systemName: "person.fill")
                    .font(.system(size: textSize, weight: .medium))
                    .foregroundStyle(.white)
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .accessibilityHidden(true)
        .onChange(of: profile.avatarImageData, initial: true) { _, _ in photo = profile.avatarImage }
    }
}
