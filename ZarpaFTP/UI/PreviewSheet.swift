import SwiftUI
import QuickLookUI

/// Quick Look incrustado en la app.
struct QuickLookView: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> QLPreviewView {
        let view = QLPreviewView(frame: .zero, style: .normal)!
        view.autostarts = true
        view.previewItem = url as NSURL
        return view
    }

    func updateNSView(_ view: QLPreviewView, context: Context) {
        if (view.previewItem as? NSURL)?.absoluteURL != url.absoluteURL {
            view.previewItem = url as NSURL
        }
    }

    static func dismantleNSView(_ view: QLPreviewView, coordinator: ()) {
        view.close()
    }
}

struct PreviewSheet: View {
    @ObservedObject var model: PreviewModel
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(model.name).font(.headline).lineLimit(1).truncationMode(.middle)
                Spacer()
                Button("Cerrar", action: onClose).keyboardShortcut(.cancelAction)
            }
            .padding(12)
            Divider()
            Group {
                switch model.state {
                case .loading(let fraction):
                    VStack(spacing: 12) {
                        ProgressView(value: fraction).frame(width: 240)
                        Text("Descargando para la vista previa…").foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                case .ready(let url):
                    QuickLookView(url: url)
                case .failed(let message):
                    VStack(spacing: 10) {
                        Image(systemName: "exclamationmark.triangle").font(.system(size: 30)).foregroundStyle(.orange)
                        Text(message).multilineTextAlignment(.center).frame(maxWidth: 360)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .frame(width: 720, height: 540)
        .onDisappear { model.cleanUp() }
    }
}
