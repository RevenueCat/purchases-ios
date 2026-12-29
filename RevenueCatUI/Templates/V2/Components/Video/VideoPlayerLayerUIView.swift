//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  VideoPlayerLayerUIView.swift
//
//  Created by RevenueCat.

import AVFoundation
@_spi(Internal) import RevenueCat
import SwiftUI

#if canImport(UIKit) && !os(watchOS)
import UIKit

// MARK: - PlayerLayerBackedView

/// A `UIView` whose backing layer is an `AVPlayerLayer`.
///
/// Using an `AVPlayerLayer` directly (rather than an `AVPlayerViewController`) avoids AVKit's
/// internal `AVPlayerController`, which observes `currentItem.*` key paths on the player. When the
/// player is an `AVQueuePlayer` driven by an `AVPlayerLooper`, those observers crash on teardown
/// because the looper swaps `currentItem` without sending KVO notifications.
final class PlayerLayerBackedView: UIView {

    override class var layerClass: AnyClass {
        return AVPlayerLayer.self
    }

    var playerLayer: AVPlayerLayer {
        // swiftlint:disable:next force_cast
        return layer as! AVPlayerLayer
    }

}

// MARK: - VideoPlayerLayerView

/// Renders a looping/auto-playing video without playback controls via an `AVPlayerLayer`.
///
/// This is the no-controls path (used for video backgrounds). It intentionally does not use
/// `AVPlayerViewController`, so the `AVPlayerLooper`/`AVQueuePlayer` KVO crash cannot occur.
@available(iOS 15.0, tvOS 15.0, *)
struct VideoPlayerLayerView: UIViewRepresentable {

    let videoURL: URL
    let shouldAutoPlay: Bool
    let contentMode: ContentMode
    let loopVideo: Bool
    let muteAudio: Bool

    @Environment(\.isPaywallPageActive) private var isPaywallPageActive

    func makeCoordinator() -> Coordinator {
        Coordinator(
            videoURL: videoURL,
            shouldAutoPlay: shouldAutoPlay,
            loopVideo: loopVideo,
            muteAudio: muteAudio,
            isPlaybackEnabled: isPaywallPageActive
        )
    }

    func makeUIView(context: Context) -> PlayerLayerBackedView {
        let view = PlayerLayerBackedView()
        view.backgroundColor = .clear
        view.isOpaque = false
        // No controls: let carousel swipes pass through (parity with the controls-hidden path).
        view.isUserInteractionEnabled = false
        view.playerLayer.player = context.coordinator.player
        view.addSubview(context.coordinator.windowObserver)

        switch contentMode {
        case .fit:
            view.playerLayer.videoGravity = .resizeAspect
        case .fill:
            view.playerLayer.videoGravity = .resizeAspectFill
        }

        return view
    }

    func updateUIView(_ uiView: PlayerLayerBackedView, context: Context) {
        context.coordinator.windowObserver.isPaywallPageActive = isPaywallPageActive
    }

    static func dismantleUIView(_ uiView: PlayerLayerBackedView, coordinator: Coordinator) {
        // Deterministically stop playback before the view/coordinator deallocates, so audio and
        // rendering stop promptly (e.g. on carousel navigation), mirroring the controls path.
        coordinator.tearDown()
        uiView.playerLayer.player = nil
    }

    @MainActor
    final class Coordinator {

        let player: AVPlayer
        let autoplayHandler: VideoAutoplayHandler
        let windowObserver: VideoPlaybackWindowObserver

        private let audioSessionHandler: VideoAudioSessionHandler?
        private var preparationTask: Task<Void, Never>?
        // Retained for the lifetime of the player so looping keeps working.
        private var looper: AVPlayerLooper?

        init(
            videoURL: URL,
            shouldAutoPlay: Bool,
            loopVideo: Bool,
            muteAudio: Bool,
            isPlaybackEnabled: Bool = true
        ) {
            let avPlayer: AVPlayer
            if loopVideo {
                avPlayer = AVQueuePlayer()
            } else {
                avPlayer = AVPlayer(playerItem: AVPlayerItem(url: videoURL))
                avPlayer.actionAtItemEnd = .pause
            }

            avPlayer.isMuted = muteAudio
            #if !os(visionOS)
            avPlayer.preventsDisplaySleepDuringVideoPlayback = false
            avPlayer.allowsExternalPlayback = false
            #endif

            self.player = avPlayer
            self.audioSessionHandler = muteAudio ? nil : VideoAudioSessionHandler()

            self.autoplayHandler = VideoAutoplayHandler(
                playbackController: avPlayer,
                lifecycleObserver: SystemAppLifecycleObserver(),
                isPlaybackEnabled: false
            )
            self.windowObserver = VideoPlaybackWindowObserver(
                autoplayHandler: self.autoplayHandler,
                isPaywallPageActive: isPlaybackEnabled
            )

            if let queuePlayer = avPlayer as? AVQueuePlayer {
                self.prepareLoopingVideo(url: videoURL, queuePlayer: queuePlayer, shouldAutoPlay: shouldAutoPlay)
            } else if shouldAutoPlay {
                self.autoplayHandler.play()
            }
        }

        func tearDown() {
            self.preparationTask?.cancel()
            self.preparationTask = nil
            // Stop lifecycle resume before pausing, so a later didBecomeActive can't restart a
            // player that's being dismantled.
            self.windowObserver.invalidate()
            self.autoplayHandler.invalidate()
            self.player.pause()
            self.audioSessionHandler?.release()
        }

        deinit {
            self.preparationTask?.cancel()
        }

        private func prepareLoopingVideo(url: URL, queuePlayer: AVQueuePlayer, shouldAutoPlay: Bool) {
            let asset = AVURLAsset(url: url)
            self.preparationTask = Task { [weak self] in
                // AVPlayerLooper blocks its calling thread if the asset's duration hasn't loaded.
                let duration = try? await withTaskCancellationHandler {
                    try Task.checkCancellation()
                    return try await asset.load(.duration)
                } onCancel: {
                    asset.cancelLoading()
                }
                guard !Task.isCancelled, let self else { return }
                self.preparationTask = nil

                let playerItem = AVPlayerItem(asset: asset)
                if let duration, duration.isNumeric, duration > .zero {
                    self.looper = AVPlayerLooper(player: queuePlayer, templateItem: playerItem)
                } else {
                    // Unknown or invalid duration still allows an attempt at regular playback.
                    queuePlayer.actionAtItemEnd = .pause
                    queuePlayer.insert(playerItem, after: nil)
                }

                if shouldAutoPlay {
                    self.autoplayHandler.play()
                }
            }
        }

    }

}
#endif
