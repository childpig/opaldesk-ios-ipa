import Foundation
#if canImport(OpalDeskCore)
import OpalDeskCore
#endif
import SwiftUI
import UIKit

enum TouchControlMode: String, CaseIterable, Identifiable {
    case directTouch = "画面触控"
    case trackpad = "触控板"

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .directTouch: return "hand.tap"
        case .trackpad: return "cursor.rays"
        }
    }
}

/// Maps an aspect-fitted video canvas into the remote Android display rectangle.
func aspectFittedRect(in viewSize: CGSize, videoWidth: Int, videoHeight: Int) -> CGRect {
    guard videoWidth > 0, videoHeight > 0,
          viewSize.width > 0, viewSize.height > 0 else {
        return CGRect(origin: .zero, size: viewSize)
    }
    let scale = min(viewSize.width / CGFloat(videoWidth), viewSize.height / CGFloat(videoHeight))
    let w = CGFloat(videoWidth) * scale
    let h = CGFloat(videoHeight) * scale
    return CGRect(
        x: (viewSize.width - w) / 2,
        y: (viewSize.height - h) / 2,
        width: w,
        height: h
    )
}

@MainActor
final class TouchInputUIView: UIView {
    var onTouchesBegan: ((Set<UITouch>) -> Void)?
    var onTouchesMoved: ((Set<UITouch>) -> Void)?
    var onTouchesEnded: ((Set<UITouch>) -> Void)?
    var onTouchesCancelled: ((Set<UITouch>) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
        backgroundColor = .clear
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        onTouchesBegan?(touches)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        onTouchesMoved?(touches)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        onTouchesEnded?(touches)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        onTouchesCancelled?(touches)
    }
}

struct TouchSurfaceView: UIViewRepresentable {
    let mode: TouchControlMode
    let controller: CastSessionController
    let remoteWidth: Int
    let remoteHeight: Int
    @Binding var cursorPosition: CGPoint

    func makeCoordinator() -> Coordinator {
        Coordinator(
            mode: mode,
            controller: controller,
            remoteWidth: remoteWidth,
            remoteHeight: remoteHeight,
            cursorPosition: $cursorPosition
        )
    }

    func makeUIView(context: Context) -> TouchInputUIView {
        let view = TouchInputUIView(frame: .zero)
        view.onTouchesBegan = context.coordinator.began
        view.onTouchesMoved = context.coordinator.moved
        view.onTouchesEnded = context.coordinator.ended
        view.onTouchesCancelled = context.coordinator.cancelled
        return view
    }

    func updateUIView(_ uiView: TouchInputUIView, context: Context) {
        context.coordinator.mode = mode
        context.coordinator.remoteWidth = remoteWidth
        context.coordinator.remoteHeight = remoteHeight
        if context.coordinator.mode != mode {
            context.coordinator.resetTransientState()
        }
    }

    @MainActor
    final class Coordinator {
        var mode: TouchControlMode
        var remoteWidth: Int
        var remoteHeight: Int
        private let controller: CastSessionController
        private let cursorPosition: Binding<CGPoint>

        private var activeTouches: [Int: (touch: UITouch, pointerId: Int32)] = [:]
        private var nextPointerId: Int32 = 1
        private var lastTrackpadPoint: CGPoint?
        private var tapStartPoint: CGPoint?
        private var tapStartDate: Date?
        private var didDrag = false
        private var longPressFired = false

        init(
            mode: TouchControlMode,
            controller: CastSessionController,
            remoteWidth: Int,
            remoteHeight: Int,
            cursorPosition: Binding<CGPoint>
        ) {
            self.mode = mode
            self.controller = controller
            self.remoteWidth = remoteWidth
            self.remoteHeight = remoteHeight
            self.cursorPosition = cursorPosition
        }

        func resetTransientState() {
            activeTouches.removeAll()
            lastTrackpadPoint = nil
            tapStartPoint = nil
            tapStartDate = nil
            didDrag = false
            longPressFired = false
        }

        // MARK: - Touch lifecycle

        func began(_ touches: Set<UITouch>) {
            guard let view = touches.first?.view else { return }
            if mode == .directTouch {
                let wasEmpty = activeTouches.isEmpty
                var added = 0
                for touch in touches.sorted(by: { $0.hashValue < $1.hashValue }) {
                    guard activeTouches[touch.hashValue] == nil else { continue }
                    let id = nextPointerId
                    nextPointerId &+= 1
                    activeTouches[touch.hashValue] = (touch, id)
                    added += 1
                }
                guard added > 0 else { return }
                let all = orderedPointers(in: view)
                if wasEmpty {
                    controller.sendTouch(action: .down, actionIndex: 0, pointers: all)
                } else {
                    let actionIndex = UInt8(clamping: max(0, all.count - added))
                    controller.sendTouch(action: .pointerDown, actionIndex: actionIndex, pointers: all)
                }
            } else {
                if touches.count == 1, let touch = touches.first {
                    let point = touch.location(in: view)
                    tapStartPoint = point
                    tapStartDate = Date()
                    lastTrackpadPoint = point
                    didDrag = false
                    longPressFired = false
                } else {
                    lastTrackpadPoint = nil
                    tapStartPoint = nil
                    didDrag = true
                }
            }
        }

        func moved(_ touches: Set<UITouch>) {
            guard let view = touches.first?.view else { return }
            if mode == .directTouch {
                for touch in touches {
                    guard let entry = activeTouches[touch.hashValue] else { continue }
                    activeTouches[touch.hashValue] = (touch, entry.pointerId)
                }
                let all = orderedPointers(in: view)
                guard !all.isEmpty else { return }
                controller.sendTouch(action: .move, actionIndex: 0, pointers: all)
                return
            }

            guard let touch = touches.first else { return }
            let point = touch.location(in: view)
            if let start = tapStartPoint,
               hypot(point.x - start.x, point.y - start.y) > 10 {
                didDrag = true
            }
            guard let previous = lastTrackpadPoint else {
                lastTrackpadPoint = point
                return
            }
            let dx = point.x - previous.x
            let dy = point.y - previous.y
            lastTrackpadPoint = point

            let cursorX = cursorPosition.wrappedValue.x * CGFloat(remoteWidth)
            let cursorY = cursorPosition.wrappedValue.y * CGFloat(remoteHeight)
            if touches.count >= 2 {
                controller.sendMouse(
                    action: .scroll,
                    x: Float(cursorX),
                    y: Float(cursorY),
                    hScroll: Float(-dx / 12.0),
                    vScroll: Float(-dy / 12.0)
                )
            } else {
                let sensitivity: CGFloat = 1.8
                let nx = clamp01(cursorPosition.wrappedValue.x + dx / max(1, view.bounds.width) * sensitivity)
                let ny = clamp01(cursorPosition.wrappedValue.y + dy / max(1, view.bounds.height) * sensitivity)
                cursorPosition.wrappedValue = CGPoint(x: nx, y: ny)
                controller.sendMouse(
                    action: .moveAbs,
                    x: Float(nx * CGFloat(remoteWidth)),
                    y: Float(ny * CGFloat(remoteHeight))
                )
            }
        }

        func ended(_ touches: Set<UITouch>) {
            guard let view = touches.first?.view else { return }
            if mode == .directTouch {
                for touch in touches.sorted(by: { $0.hashValue < $1.hashValue }) {
                    guard let entry = activeTouches.removeValue(forKey: touch.hashValue) else { continue }
                    let endedPointer = makePointer(entry.touch, id: entry.pointerId, in: view)
                    let before = (orderedPointers(in: view) + [endedPointer])
                        .sorted { $0.pointerId < $1.pointerId }
                    if before.count == 1 {
                        controller.sendTouch(action: .up, actionIndex: 0, pointers: before)
                    } else {
                        let actionIndex = UInt8(clamping: before.count - 1)
                        controller.sendTouch(action: .pointerUp, actionIndex: actionIndex, pointers: before)
                    }
                }
                return
            }

            guard touches.count == 1, !didDrag, let startDate = tapStartDate else {
                lastTrackpadPoint = nil
                tapStartPoint = nil
                return
            }
            let elapsed = Date().timeIntervalSince(startDate)
            let x = Float(cursorPosition.wrappedValue.x * CGFloat(remoteWidth))
            let y = Float(cursorPosition.wrappedValue.y * CGFloat(remoteHeight))
            if elapsed < 0.25 {
                controller.sendMouse(action: .buttonDown, x: x, y: y, buttons: .primary)
                controller.sendMouse(action: .buttonUp, x: x, y: y, buttons: .primary)
            } else if !longPressFired {
                controller.sendMouse(action: .buttonDown, x: x, y: y, buttons: .secondary)
                controller.sendMouse(action: .buttonUp, x: x, y: y, buttons: .secondary)
            }
            lastTrackpadPoint = nil
            tapStartPoint = nil
            tapStartDate = nil
            longPressFired = false
        }

        func cancelled(_ touches: Set<UITouch>) {
            if mode == .directTouch, let view = touches.first?.view {
                let all = orderedPointers(in: view)
                if !all.isEmpty {
                    controller.sendTouch(action: .cancel, actionIndex: 0, pointers: all)
                }
                activeTouches.removeAll()
            } else {
                resetTransientState()
            }
        }

        // MARK: - Helpers

        private func orderedPointers(in view: UIView) -> [TouchPointer] {
            activeTouches.keys.sorted().compactMap { key in
                guard let entry = activeTouches[key] else { return nil }
                return makePointer(entry.touch, id: entry.pointerId, in: view)
            }
        }

        private func makePointer(_ touch: UITouch, id: Int32, in view: UIView) -> TouchPointer {
            let location = touch.location(in: view)
            let fitted = aspectFittedRect(in: view.bounds.size, videoWidth: remoteWidth, videoHeight: remoteHeight)
            let nx = fitted.width > 0 ? (location.x - fitted.minX) / fitted.width : 0.5
            let ny = fitted.height > 0 ? (location.y - fitted.minY) / fitted.height : 0.5
            return TouchPointer(
                pointerId: id,
                x: Float(clamp01(nx) * CGFloat(remoteWidth)),
                y: Float(clamp01(ny) * CGFloat(remoteHeight)),
                pressure: Float(touch.force > 0 ? touch.force : 1.0)
            )
        }

        private func clamp01(_ value: CGFloat) -> CGFloat {
            min(max(value, 0), 1)
        }
    }
}
