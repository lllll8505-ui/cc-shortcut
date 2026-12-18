//
//  MouseSettingsView.swift
//  CC Shortcut
//

import SwiftUI

struct MouseSettingsView: View {
    @EnvironmentObject private var store: MouseSettingsStore

    var body: some View {
        Form {
            Section {
                Toggle("세로 스크롤 방향 반대로", isOn: $store.settings.reverseVertical)
                Toggle("가로 스크롤 방향 반대로", isOn: $store.settings.reverseHorizontal)
            } header: {
                Text("스크롤 방향")
            } footer: {
                note("휠이 달린 마우스에만 적용돼요. 트랙패드와 Magic Mouse는 그대로예요.")
            }

            Section {
                Toggle("가속 없이 일정하게 스크롤", isOn: $store.settings.linearScroll)
                Stepper(value: $store.settings.linearLines, in: 1...10) {
                    Text("휠 한 칸에 \(store.settings.linearLines)줄")
                }
                .disabled(!store.settings.linearScroll)
            } header: {
                Text("스크롤 속도")
            } footer: {
                note("휠을 빨리 돌려도 한 칸에 항상 같은 만큼만 움직여요.")
            }

            Section {
                Toggle("포인터 가속 끄기", isOn: $store.settings.disablePointerAcceleration)
                Toggle("포인터 속도 직접 정하기", isOn: $store.settings.customPointerSpeed)
                HStack {
                    Slider(value: $store.settings.pointerSpeed, in: 0.3...3.0, step: 0.1) {
                        Text("속도")
                    } minimumValueLabel: {
                        Image(systemName: "tortoise")
                    } maximumValueLabel: {
                        Image(systemName: "hare")
                    }
                    Text(String(format: "%.1f배", store.settings.pointerSpeed))
                        .monospacedDigit()
                        .frame(width: 44, alignment: .trailing)
                }
                .disabled(!store.settings.customPointerSpeed)
            } header: {
                Text("포인터")
            } footer: {
                note("마우스에만 적용돼요. 끄거나 앱을 종료하면 원래 설정으로 돌아가요.")
            }

            Section {
                ButtonActionRow(title: "가운데 버튼 (휠 클릭)", button: 2)
                ButtonActionRow(title: "뒤쪽 옆 버튼", button: 3)
                ButtonActionRow(title: "앞쪽 옆 버튼", button: 4)
                ButtonActionRow(title: "제스처 버튼 (엄지 받침)", button: 5)
            } header: {
                Text("마우스 버튼")
            } footer: {
                note("'뒤로/앞으로 가기'는 ⌘[ / ⌘] 를 보내요. 로지텍 Options+ 같은 앱이 버튼을 먼저 가로채면 작동하지 않을 수 있어요.")
            }
        }
        .formStyle(.grouped)
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
    }
}

private struct ButtonActionRow: View {
    @EnvironmentObject private var store: MouseSettingsStore
    let title: String
    let button: Int

    private enum Kind: Hashable { case passthrough, back, forward, missionControl, shortcut }

    private var action: ButtonAction {
        store.settings.buttonActions[button] ?? .passthrough
    }

    private var kind: Binding<Kind> {
        Binding {
            switch action {
            case .passthrough: return .passthrough
            case .back: return .back
            case .forward: return .forward
            case .missionControl: return .missionControl
            case .shortcut: return .shortcut
            }
        } set: { newKind in
            switch newKind {
            case .passthrough: setAction(nil)
            case .back: setAction(.back)
            case .forward: setAction(.forward)
            case .missionControl: setAction(.missionControl)
            case .shortcut:
                if case .shortcut = action { return }
                setAction(.shortcut(keyCode: nil, modifiers: []))
            }
        }
    }

    private var shortcutKeyCode: Binding<Int?> {
        Binding {
            if case let .shortcut(keyCode, _) = action { return keyCode }
            return nil
        } set: { newValue in
            setAction(.shortcut(keyCode: newValue, modifiers: shortcutModifiers.wrappedValue))
        }
    }

    private var shortcutModifiers: Binding<Modifiers> {
        Binding {
            if case let .shortcut(_, modifiers) = action { return modifiers }
            return []
        } set: { newValue in
            setAction(.shortcut(keyCode: shortcutKeyCode.wrappedValue, modifiers: newValue))
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker(title, selection: kind) {
                Text("기본 동작").tag(Kind.passthrough)
                Text("뒤로 가기").tag(Kind.back)
                Text("앞으로 가기").tag(Kind.forward)
                Text("Mission Control (열린 창 모두 보기)").tag(Kind.missionControl)
                Text("단축키 지정").tag(Kind.shortcut)
            }
            if kind.wrappedValue == .shortcut {
                KeyCaptureField(
                    title: "클릭하고 보낼 키 조합을 입력",
                    keyCode: shortcutKeyCode,
                    modifiers: shortcutModifiers
                )
            }
        }
    }

    private func setAction(_ newAction: ButtonAction?) {
        store.settings.buttonActions[button] = newAction
    }
}
