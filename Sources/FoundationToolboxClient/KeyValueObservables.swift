#if os(macOS) || os(iOS) || os(visionOS)
import AVFoundation
import FoundationToolbox
import SwiftUI

// MARK: - `KeyValueObservable`

// Before the 26 releases `AVPlayer` supports key-value observing and nothing
// SwiftUI can follow (from then on, see `AVPlayer.isObservationEnabled`).
// Wrapped, its own properties are read directly: no copies of them, and no
// observation tokens to keep. The wrapper is kept in `@State`; one made inside
// `body` would be released right away and never report anything.

/// Follows and controls a player.
@available(SwiftStdlib 5.9, *)
struct PlayerControls: View {
    @State private var player = KeyValueObservable(AVPlayer())

    var body: some View {
        // A writable property binds like one of an `@Observable` class.
        @Bindable var player = player
        VStack {
            Text(player.timeControlStatus == .playing ? "Playing" : "Paused")
            // Both levels are followed: a new item, and the status of this one.
            if player.value(for: \.currentItem?.status) == .failed {
                Text("The item cannot be played")
            }
            Slider(value: $player.volume)
            // Methods are called on the object itself.
            Button("Play") { player.object.play() }
        }
    }
}

/// Computes from the wrapped object instead of copying it into a stored
/// property: whoever reads `isSilent` is told when the player changes.
@available(SwiftStdlib 5.9, *)
@Observable
final class PlayerModel {
    private let player: KeyValueObservable<AVPlayer>

    init(player: AVPlayer) {
        self.player = KeyValueObservable(player)
    }

    var isSilent: Bool { player.isMuted || player.volume == 0 }
}

/// Outside SwiftUI, tracking works as with any `@Observable` class.
@available(SwiftStdlib 5.9, *)
func exerciseKeyValueObservables() -> Bool {
    let player = AVPlayer()
    let model = PlayerModel(player: player)
    let isSilent = withObservationTracking {
        model.isSilent
    } onChange: {
        print("The player's mute state or volume changed")
    }
    player.isMuted = true
    return isSilent
}
#endif
