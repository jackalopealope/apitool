import SwiftUI

/// Full-screen two-factor lock gate: Face ID (Secure Enclave) plus the
/// app PIN/password. Both must pass before the app content is shown.
struct AppLockView: View {
    @EnvironmentObject private var appLock: AppLock

    @State private var credential = ""
    @State private var errorText: String?
    @State private var now = Date()

    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        ZStack {
            Color(.systemBackground).ignoresSafeArea()
            VStack(spacing: 20) {
                Image(systemName: "lock.shield.fill")
                    .font(.system(size: 44))
                    .foregroundStyle(.tint)
                Text("Wiki Native is locked")
                    .font(.title3.weight(.semibold))

                if appLock.needsBiometrics {
                    HStack(spacing: 8) {
                        Image(systemName: appLock.biometricsPassed ? "checkmark.circle.fill" : "faceid")
                            .foregroundStyle(appLock.biometricsPassed ? .green : .secondary)
                        Text(appLock.biometricsPassed ? "\(appLock.biometryName) verified" : "\(appLock.biometryName) required")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        if !appLock.biometricsPassed {
                            Button("Use \(appLock.biometryName)") {
                                Task { await appLock.authenticateBiometrics() }
                            }
                            .font(.subheadline)
                        }
                    }
                }

                SecureField(appLock.config.mode == .pin ? "PIN" : "Password", text: $credential)
                    .keyboardType(appLock.config.mode == .pin ? .numberPad : .default)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .multilineTextAlignment(.center)
                    .padding()
                    .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
                    .frame(maxWidth: 280)
                    .disabled(appLock.isBackedOff)
                    .onSubmit { submit() }

                if let errorText {
                    Text(errorText)
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
                if appLock.isBackedOff, let until = appLock.backoffUntil {
                    Text("Too many attempts. Try again in \(max(0, Int(until.timeIntervalSince(now).rounded(.up))))s.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Button("Unlock") { submit() }
                    .buttonStyle(.borderedProminent)
                    .disabled(credential.isEmpty || appLock.isBackedOff)
            }
            .padding()
        }
        .onAppear {
            Task { await appLock.authenticateBiometrics() }
        }
        .onReceive(timer) { date in now = date }
    }

    private func submit() {
        if appLock.verifyCredential(credential) {
            credential = ""
            errorText = nil
            if appLock.needsBiometrics, !appLock.biometricsPassed {
                Task { await appLock.authenticateBiometrics() }
            }
        } else {
            credential = ""
            errorText = "Wrong \(appLock.config.mode.label.lowercased())."
        }
    }
}

/// Set / change the app-lock credential. Used for first-time setup and
/// for changes (change requires the current credential first).
struct AppLockSetupView: View {
    @EnvironmentObject private var appLock: AppLock
    @Environment(\.dismiss) private var dismiss

    var changing: Bool = false

    @State private var mode: AppLock.CredentialMode = .pin
    @State private var current = ""
    @State private var newCredential = ""
    @State private var confirm = ""
    @State private var errorText: String?

    var body: some View {
        NavigationStack {
            Form {
                if changing {
                    Section("Current \(appLock.config.mode.label.lowercased())") {
                        SecureField("Current \(appLock.config.mode.label.lowercased())", text: $current)
                            .keyboardType(appLock.config.mode == .pin ? .numberPad : .default)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                }
                Section("New credential") {
                    Picker("Type", selection: $mode) {
                        ForEach(AppLock.CredentialMode.allCases) { m in
                            Text(m.label).tag(m)
                        }
                    }
                    SecureField(mode == .pin ? "New PIN (4–8 digits)" : "New password (6+ characters)", text: $newCredential)
                        .keyboardType(mode == .pin ? .numberPad : .default)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("Confirm", text: $confirm)
                        .keyboardType(mode == .pin ? .numberPad : .default)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                Section {
                    Text("Unlocking will require both \(appLock.biometryName) and this \(mode.label.lowercased()). There is no recovery if you forget it — the lock can only be removed by deleting the app's data.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                if let errorText {
                    Section {
                        Text(errorText)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle(changing ? "Change \(appLock.config.mode.label)" : "Set Up App Lock")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                }
            }
        }
        .onAppear { mode = appLock.config.mode }
    }

    private func save() {
        if changing, !AppLock.verify(candidate: current, config: appLock.config) {
            errorText = "Current \(appLock.config.mode.label.lowercased()) is wrong."
            return
        }
        let trimmed = newCredential.trimmingCharacters(in: .whitespaces)
        if mode == .pin {
            guard trimmed.count >= 4, trimmed.count <= 8, trimmed.allSatisfy(\.isNumber) else {
                errorText = "PIN must be 4–8 digits."
                return
            }
        } else {
            guard trimmed.count >= 6 else {
                errorText = "Password must be at least 6 characters."
                return
            }
        }
        guard trimmed == confirm.trimmingCharacters(in: .whitespaces) else {
            errorText = "Entries don't match."
            return
        }
        appLock.setCredential(trimmed, mode: mode)
        dismiss()
    }
}

/// Turn off App Lock: requires the current credential and, when
/// biometrics are part of the lock, a successful biometric check.
struct AppLockDisableView: View {
    @EnvironmentObject private var appLock: AppLock
    @Environment(\.dismiss) private var dismiss

    @State private var current = ""
    @State private var errorText: String?
    @State private var biometricsOK = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Confirm it's you") {
                    SecureField("Current \(appLock.config.mode.label.lowercased())", text: $current)
                        .keyboardType(appLock.config.mode == .pin ? .numberPad : .default)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    if appLock.needsBiometrics {
                        HStack(spacing: 8) {
                            Image(systemName: biometricsOK ? "checkmark.circle.fill" : "faceid")
                                .foregroundStyle(biometricsOK ? .green : .secondary)
                            Text(biometricsOK ? "\(appLock.biometryName) verified" : "\(appLock.biometryName) required")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                            Spacer()
                            if !biometricsOK {
                                Button("Use \(appLock.biometryName)") {
                                    Task {
                                        await appLock.authenticateBiometrics()
                                        biometricsOK = appLock.biometricsPassed
                                    }
                                }
                                .font(.subheadline)
                            }
                        }
                    }
                }
                if let errorText {
                    Section {
                        Text(errorText)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("Turn Off App Lock")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Turn Off", role: .destructive) { confirm() }
                }
            }
        }
    }

    private func confirm() {
        guard AppLock.verify(candidate: current, config: appLock.config) else {
            errorText = "Current \(appLock.config.mode.label.lowercased()) is wrong."
            return
        }
        if appLock.needsBiometrics, !biometricsOK {
            errorText = "Verify with \(appLock.biometryName) first."
            return
        }
        appLock.disable()
        dismiss()
    }
}
