import DeezDownKit
import SwiftUI

struct SignInScreen: View {
    @Environment(AppModel.self) private var model
    @State private var method: SignInPage.Method?
    @State private var showsCookie = false
    @State private var arl = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 22) {
            VStack(spacing: 10) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 88, height: 88)
                Text("DeezDown")
                    .font(.system(size: 30, weight: .semibold, design: .rounded))
                    .tracking(-0.5)
                Text("Sign in with your Deezer account to browse and download your library.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            VStack(spacing: 10) {
                Button { method = .email } label: {
                    Label("Continue with Email", systemImage: "envelope.fill").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                Button { method = .google } label: {
                    Label {
                        Text("Continue with Google")
                    } icon: {
                        Image(.google).resizable().frame(width: 15, height: 15)
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .foregroundStyle(.primary)
            }
            .controlSize(.large)

            // Both are laid out from the start, so bringing up the field moves nothing above it.
            ZStack(alignment: .top) {
                Button("Use a session cookie instead") {
                    showsCookie = true
                    focused = true
                }
                .buttonStyle(.link)
                .foregroundStyle(.brand)
                .opacity(showsCookie ? 0 : 1)
                .disabled(showsCookie)

                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        SecureField("Session cookie", text: $arl, prompt: Text("The arl cookie"))
                            .textFieldStyle(.roundedBorder)
                            .labelsHidden()
                            .focused($focused)
                            .onSubmit(submitARL)
                        Button("Sign In", action: submitARL).disabled(arl.isEmpty)
                    }
                    Text("For when the sign-in page won't do: your browser keeps it for deezer.com under the name `arl`.")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .opacity(showsCookie ? 1 : 0)
                .disabled(!showsCookie)
            }
            .animation(Motion.quick, value: showsCookie)

            status.frame(minHeight: 16)
        }
        .disabled(model.signInState == .signingIn)
        .frame(width: 340)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .sheet(item: $method) { WebSignInSheet(method: $0) }
    }

    @ViewBuilder
    private var status: some View {
        switch model.signInState {
        case .signingIn:
            ProgressView().controlSize(.small)
        case .failed(let reason):
            Label(reason, systemImage: "exclamationmark.triangle.fill")
                .font(.caption)
                .foregroundStyle(.failure)
        default:
            EmptyView()
        }
    }

    private func submitARL() {
        let value = arl.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        Task { await model.signIn(arl: value) }
    }
}

private struct WebSignInSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let method: SignInPage.Method

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(SignInPage.title).font(.headline)
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            Divider()
            SignInWebView(method: method) { arl in
                dismiss()
                Task { await model.signIn(arl: arl) }
            }
            .frame(width: SignInPage.size.width, height: SignInPage.size.height)
        }
    }
}

private struct SignInWebView: NSViewRepresentable {
    let method: SignInPage.Method
    let onARL: (String) -> Void

    func makeNSView(context: Context) -> SignInPage { SignInPage(method, onARL: onARL) }
    func updateNSView(_ page: SignInPage, context: Context) {}
}
