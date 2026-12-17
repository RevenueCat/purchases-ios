//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  VideoPlayerView.swift
//
//  Created by Jacob Zivan Rakidzich on 8/18/25.

import AVKit
import SwiftUI

#if os(macOS)
import AppKit
#elseif canImport(UIKit)
import UIKit
#endif
#if os(watchOS)
import AVFoundation
#endif

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
struct VideoPlayerView: View {
    let videoURL: URL
    let shouldAutoPlay: Bool
    let contentMode: ContentMode
    let showControls: Bool
    let loopVideo: Bool
    let muteAudio: Bool

    @Environment(\.accessibilityReduceMotion) var reduceMotion

    #if DEBUG
    @Environment(\.isRunningSnapshots)
    private var isRunningSnapshots
    #endif

    var body: some View {
        #if DEBUG
        self.videoPlayer(
            shouldAutoPlay: self.shouldAutoPlay && !self.reduceMotion && !self.isRunningSnapshots
        )
            .overlay {
                if self.isRunningSnapshots {
                    // Keep the real player in the layout, but hide frames that vary with loading and playback timing.
                    StaticVideoPoster()
                }
            }
        #else
        self.videoPlayer(shouldAutoPlay: self.shouldAutoPlay && !self.reduceMotion)
        #endif
    }

    @ViewBuilder
    private func videoPlayer(shouldAutoPlay: Bool) -> some View {
#if os(macOS)
        if showControls {
            ViewWithControls(
                url: videoURL,
                shouldAutoPlay: shouldAutoPlay,
                contentMode: contentMode,
                loopVideo: loopVideo,
                muteAudio: muteAudio
            )
        } else {

            // WIP: Need to create a macOS version of the view with controls and a clear background.
            VideoPlayerNSView(
                videoURL: videoURL,
                shouldAutoPlay: shouldAutoPlay,
                contentMode: contentMode,
                loopVideo: loopVideo,
                muteAudio: muteAudio
            )
        }
#elseif os(watchOS)
        // Hiding controls on watchOS is not officially supported by Apple,
        // disabling hit testing will prevent the user from being able to get them to show.
        // Additionally, setting the action at end to .none will prevent them from displaying before looping.
        ViewWithControls(
            url: videoURL,
            shouldAutoPlay: shouldAutoPlay,
            contentMode: contentMode,
            loopVideo: loopVideo,
            muteAudio: muteAudio,
            actionAtEnd: (showControls && !loopVideo) ? .pause : .none
        )
        .allowsHitTesting(showControls)
#elseif canImport(UIKit)
        if showControls {
            // Controls require AVPlayerViewController for the playback UI.
            VideoPlayerUIView(
                videoURL: videoURL,
                shouldAutoPlay: shouldAutoPlay,
                contentMode: contentMode,
                loopVideo: loopVideo,
                muteAudio: muteAudio
            )
            .allowsHitTesting(true)
        } else {
            // No controls (e.g. backgrounds): render via AVPlayerLayer to avoid AVKit's internal
            // AVPlayerController, whose KVO observers crash when fed an AVPlayerLooper-driven queue player.
            VideoPlayerLayerView(
                videoURL: videoURL,
                shouldAutoPlay: shouldAutoPlay,
                contentMode: contentMode,
                loopVideo: loopVideo,
                muteAudio: muteAudio
            )
            .allowsHitTesting(false)
        }
#endif
    }

    private struct ViewWithControls: View {
        let notificationCenter: NotificationCenter = .default
        let player: AVPlayer
        #if os(macOS)
        let contentMode: ContentMode
        #endif
        #if !os(watchOS)
        let looper: AVPlayerLooper?
        #else
        let loopVideo: Bool
        #endif

        init(
            url: URL,
            shouldAutoPlay: Bool,
            contentMode: ContentMode,
            loopVideo: Bool,
            muteAudio: Bool,
            actionAtEnd: AVPlayer.ActionAtItemEnd = .pause
        ) {
            let item = AVPlayerItem(url: url)

            let avPlayer: AVPlayer
            #if !os(watchOS)
            if loopVideo {
                let aVQueuePlayer = AVQueuePlayer()
                self.looper = AVPlayerLooper(player: aVQueuePlayer, templateItem: item)
                avPlayer = aVQueuePlayer
            } else {
                avPlayer = AVPlayer(playerItem: item)
                avPlayer.actionAtItemEnd = actionAtEnd
                self.looper = nil
            }
            #else
            avPlayer = AVPlayer(playerItem: item)
            avPlayer.actionAtItemEnd = actionAtEnd
            self.loopVideo = loopVideo
            #endif

            avPlayer.isMuted = muteAudio

            self.player = avPlayer
            #if os(macOS)
            self.contentMode = contentMode
            #endif

            if shouldAutoPlay {
                player.play()
            }
        }

        #if os(watchOS)
        // Prefer the modern class-scoped notification name, but fall back to the legacy constant on
        // older compilers/SDKs (pre-Swift 5.9 / Xcode 15) where
        // `AVPlayerItem.didPlayToEndTimeNotification` doesn't exist.
        private var didPlayToEndTimeNotification: NSNotification.Name {
            #if compiler(>=5.9)
            return AVPlayerItem.didPlayToEndTimeNotification
            #else
            return NSNotification.Name.AVPlayerItemDidPlayToEndTime
            #endif
        }
        #endif

        var body: some View {
            #if os(macOS)
            MacVideoPlayerWithControls(player: player, contentMode: contentMode)
            #else
            VideoPlayer(player: player)
            #if os(watchOS)
                // This is less reliable than using the AVPlayerLooper.
                // Unfortunately, that is not available on watchOS
                .onReceive(notificationCenter.publisher(for: didPlayToEndTimeNotification)) { _ in
                    if loopVideo {
                        player.seek(to: .zero)
                        player.play()
                    }
                }
            #endif
            #endif
        }
    }

    #if os(macOS)
    private struct MacVideoPlayerWithControls: NSViewRepresentable {

        let player: AVPlayer
        let contentMode: ContentMode

        func makeNSView(context: Context) -> AVPlayerView {
            let view = AVPlayerView()
            view.controlsStyle = .inline
            return view
        }

        func updateNSView(_ view: AVPlayerView, context: Context) {
            if view.player !== self.player {
                view.player = self.player
            }
            let gravity: AVLayerVideoGravity = self.contentMode == .fill ? .resizeAspectFill : .resizeAspect
            if view.videoGravity != gravity {
                view.videoGravity = gravity
            }
        }

    }
    #endif

}

#if DEBUG
/// Deterministic snapshot-only stand-in for remote video playback.
@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
private struct StaticVideoPoster: View {

    var body: some View {
        ZStack {
            Color.gray
            Image(systemName: "play.fill")
                .font(.largeTitle)
                .foregroundStyle(.white)
        }
    }

}
#endif

private struct PaywallPageActiveKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    var isPaywallPageActive: Bool {
        get { self[PaywallPageActiveKey.self] }
        set { self[PaywallPageActiveKey.self] = newValue }
    }
}

// Removed macOS because SnapshotPreviews was not reliably ignoring UIKit.
#if os(iOS) || os(watchOS)
@available(iOS 18.0, watchOS 8.0, *)
struct VideoViewPreviews: PreviewProvider {

    static var previews: some View {

        List {
            Section("No controls or loop") {
                VideoPlayerView(
                    videoURL: .init(
                        string: "https://videos.pexels.com/video-files/5532767/5532767-uhd_1440_2732_25fps.mp4"
                    )!,
                    shouldAutoPlay: true,
                    contentMode: .fit,
                    showControls: false,
                    loopVideo: false,
                    muteAudio: true
                ).frame(height: 400)
            }

            Section("No controls, w/ loop") {
                VideoPlayerView(
                    videoURL: .init(
                        string: "https://videos.pexels.com/video-files/5532767/5532767-uhd_1440_2732_25fps.mp4"
                    )!,
                    shouldAutoPlay: true,
                    contentMode: .fit,
                    showControls: false,
                    loopVideo: true,
                    muteAudio: true
                ).frame(height: 400)
            }

            Section("Controls, no loop") {
                VideoPlayerView(
                    videoURL: .init(
                        string: "https://videos.pexels.com/video-files/5532767/5532767-uhd_1440_2732_25fps.mp4"
                    )!,
                    shouldAutoPlay: true,
                    contentMode: .fit,
                    showControls: true,
                    loopVideo: false,
                    muteAudio: true
                ).frame(height: 400)
            }

            Section("Loop + controls") {
                VideoPlayerView(
                    videoURL: .init(
                        string: "https://videos.pexels.com/video-files/5532767/5532767-uhd_1440_2732_25fps.mp4"
                    )!,
                    shouldAutoPlay: true,
                    contentMode: .fit,
                    showControls: true,
                    loopVideo: true,
                    muteAudio: true
                ).frame(height: 400)
            }
        }
    }
}
#endif
