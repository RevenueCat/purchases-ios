//
//  ProgressView.swift
//
//
//  Created by Nacho Soto on 12/20/23.
//

import Foundation
import SwiftUI

/// `SwiftUI.ProgressView` overload that becomes non-animated during snapshots.
@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
struct ProgressView: View {

    #if DEBUG
    @Environment(\.isRunningSnapshots)
    private var isRunningSnapshots
    #endif

    var body: some View {
        #if DEBUG
        if self.isRunningSnapshots {
            // The indeterminate SwiftUI spinner advances while it is captured, producing unstable snapshot pixels.
            StaticProgressView()
        } else {
            SwiftUI.ProgressView()
        }
        #else
        SwiftUI.ProgressView()
        #endif
    }

}

#if DEBUG
/// Deterministic snapshot-only stand-in for SwiftUI's indeterminate progress view.
///
/// It inherits environment tints, but cannot observe colors stored inside an opaque `ProgressViewStyle`, such as
/// `CircularProgressViewStyle(tint:)`. Those snapshots therefore use the inherited tint instead.
@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
private struct StaticProgressView: View {

    var body: some View {
        Circle()
            .trim(from: 0, to: 0.75)
            .stroke(style: .init(lineWidth: 3, lineCap: .round))
            .foregroundStyle(.tint)
            .rotationEffect(.degrees(-90))
            .frame(width: 20, height: 20)
    }

}
#endif
