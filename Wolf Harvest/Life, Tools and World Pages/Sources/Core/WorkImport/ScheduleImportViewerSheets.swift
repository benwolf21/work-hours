import SwiftUI
import PDFKit

/// Lets the review screen open the exact original file that was imported — a photo (pinch-to-zoom) or
/// a PDF (page-viewable) — without the user ever having to leave Wolf and go hunting through Photos or
/// Files for it again.
struct OriginalScheduleViewerSheet: View {
    let record: ScheduleImportRecord
    let theme: WolfTheme
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if record.sourceType == .pdf {
                    SchedulePDFView(url: ScheduleImportStore.shared.sourceFileURL(for: record))
                } else if let uiImage = UIImage(contentsOfFile: ScheduleImportStore.shared.sourceFileURL(for: record).path) {
                    ZoomableImageView(image: uiImage)
                } else {
                    Text("Couldn't load the original file.")
                        .foregroundColor(.secondary)
                }
            }
            .navigationTitle("Original Schedule")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

struct RawScheduleTextSheet: View {
    let record: ScheduleImportRecord
    let theme: WolfTheme
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if !record.warnings.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Warnings")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundColor(.orange)
                            ForEach(record.warnings, id: \.self) { warning in
                                Text("• \(warning)")
                                    .font(.system(size: 12.5, weight: .regular))
                                    .foregroundColor(.orange)
                            }
                        }
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text("Extracted Text")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundColor(theme.primaryText)
                        Text(record.extractedText.isEmpty ? "No text was extracted from this file." : record.extractedText)
                            .font(.system(size: 12.5, weight: .regular, design: .monospaced))
                            .foregroundColor(theme.primaryText.opacity(0.85))
                            .textSelection(.enabled)
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .navigationTitle("Raw Extracted Text")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

#if canImport(UIKit)
private struct SchedulePDFView: UIViewRepresentable {
    let url: URL

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.document = PDFDocument(url: url)
        context.coordinator.shown = url
        return view
    }

    // A new document is set after the SwiftUI update, never inside it (same spin as Paperwork's preview).
    func updateUIView(_ uiView: PDFView, context: Context) {
        let box = context.coordinator
        guard box.shown != url else { return }
        box.shown = url
        let fresh = url
        DispatchQueue.main.async { [weak uiView] in
            guard let uiView, box.shown == fresh else { return }
            uiView.document = PDFDocument(url: fresh)
        }
    }
    func makeCoordinator() -> Box { Box() }
    final class Box { var shown: URL? }
}

#else
private struct SchedulePDFView: NSViewRepresentable {
    let url: URL
    func makeNSView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.document = PDFDocument(url: url)
        return view
    }
    func updateNSView(_ view: PDFView, context: Context) {
        if view.document?.documentURL != url { view.document = PDFDocument(url: url) }
    }
}
#endif
