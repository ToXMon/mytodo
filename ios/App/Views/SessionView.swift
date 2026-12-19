import SwiftUI

struct SessionView: View {
    @Environment(AppModel.self) private var model
    @State private var typed = ""

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if let session = model.session {
                    if session.offline {
                        OfflineBanner(expanded: Binding(
                            get: { model.showOfflineDetail },
                            set: { model.showOfflineDetail = $0 }
                        ))
                    } else if session.showBackOnline {
                        Text(AppCopy.Offline.backOnline)
                            .frame(maxWidth: .infinity)
                            .padding(8)
                            .background(Color.green.opacity(0.15))
                    }

                    if let banner = session.failoverBanner {
                        FailoverBannerView(kind: banner) {
                            session.dismissFailoverBanner()
                        } onTryAgain: {
                            Task { await session.resumePendingCloudIfAny() }
                        }
                    }

                    statusHeader(session)

                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            if !session.agentReply.isEmpty {
                                Text(session.agentReply)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            if !session.voice.lastTranscript.isEmpty {
                                Text(session.voice.lastTranscript)
                                    .foregroundStyle(.secondary)
                                    .accessibilityIdentifier("session.partialTranscript")
                            }
                            Text("Status: \(session.subState.statusLine)")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .accessibilityIdentifier("session.status")
                        }
                        .padding()
                    }

                    HStack {
                        TextField(AppCopy.Session.typedPlaceholder, text: $typed)
                            .textFieldStyle(.roundedBorder)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .accessibilityIdentifier("session.typedInput")
                        Button(AppCopy.Session.sendTyped) {
                            let text = typed
                            typed = ""
                            Task { await session.handleTypedInput(text) }
                        }
                        .disabled(typed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .accessibilityIdentifier("session.sendTyped")
                    }
                    .padding()
                }
            }
            .navigationTitle(AppCopy.appName)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(AppCopy.Session.openBrowser) {
                        model.showBrowser = true
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(AppCopy.Status.stop) {
                        Task { await model.leaveSession() }
                    }
                    .accessibilityIdentifier("session.stop")
                }
            }
        }
    }

    @ViewBuilder
    private func statusHeader(_ session: SessionController) -> some View {
        HStack {
            Circle()
                .fill(session.capture.isCapturing && !session.capture.isPaused ? Color.red : Color.secondary)
                .frame(width: 10, height: 10)
                .accessibilityLabel(AppCopy.Status.compactSharing)
            Text(session.subState.statusLine)
                .font(.subheadline.weight(.semibold))
            Spacer()
            if session.capture.isPaused {
                Button(AppCopy.Status.resume) {
                    Task { await session.handleTypedInput("resume") }
                }
                .accessibilityIdentifier("session.resume")
            } else {
                Button(AppCopy.Status.pause) {
                    Task { await session.handleTypedInput("pause") }
                }
                .accessibilityIdentifier("session.pause")
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 10)
        .background(.bar)
    }
}
