/// Optional v1 capability: a missing state field means the peer predates screensavers.
///
/// Only `off` and `matrix` are understood by every remote. The music visualizers are sent
/// only to connections that declare ``Screensaver/pickerFeature`` in `requestState`; other
/// connections see any active screensaver projected as `matrix` (see ``Screensaver/legacy``).
public enum Screensaver: String, Codable, Sendable, Equatable, CaseIterable {
    case off
    case matrix
    case aurora
    case bloom
    case kaleido
    case nebula
    case bubbles

    /// `requestState` feature declared by remotes that understand every case and the
    /// `PlayerState.screensavers` catalog.
    public static let pickerFeature = "screensavers.v2"

    /// Screensavers a Mac can start, in display order.
    public static let catalog: [Screensaver] = [
        .matrix, .aurora, .bloom, .kaleido, .nebula, .bubbles,
    ]

    /// The value an older remote can decode: any running screensaver reads as Matrix,
    /// so its state stays decodable and its Turn Off command still stops the screensaver.
    public var legacy: Screensaver { self == .off ? .off : .matrix }

    public var isActive: Bool { self != .off }
}
