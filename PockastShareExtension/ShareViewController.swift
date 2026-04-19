import UIKit
import UniformTypeIdentifiers

private let kAppGroupID = "group.com.pockast.app"
private let kDocxUTI   = "org.openxmlformats.officedocument.wordprocessingml.document"

private struct PendingImport: Encodable {
    let id: String
    let title: String
    let body: String
    let addedAt: String
}

final class ShareViewController: UIViewController {

    private let containerView: UIView = {
        let v = UIView()
        v.backgroundColor = .systemBackground
        v.layer.cornerRadius = 16
        v.layer.masksToBounds = true
        v.translatesAutoresizingMaskIntoConstraints = false
        return v
    }()

    private let appLabel: UILabel = {
        let l = UILabel()
        l.text = "Pockast"
        l.font = .systemFont(ofSize: 17, weight: .semibold)
        l.textAlignment = .center
        l.translatesAutoresizingMaskIntoConstraints = false
        return l
    }()

    private let iconLabel: UILabel = {
        let l = UILabel()
        l.text = "🎙️"
        l.font = .systemFont(ofSize: 40)
        l.textAlignment = .center
        l.translatesAutoresizingMaskIntoConstraints = false
        return l
    }()

    private let statusLabel: UILabel = {
        let l = UILabel()
        l.text = "Reading document…"
        l.font = .systemFont(ofSize: 15)
        l.textColor = .secondaryLabel
        l.textAlignment = .center
        l.numberOfLines = 3
        l.translatesAutoresizingMaskIntoConstraints = false
        return l
    }()

    private let spinner: UIActivityIndicatorView = {
        let s = UIActivityIndicatorView(style: .medium)
        s.hidesWhenStopped = true
        s.translatesAutoresizingMaskIntoConstraints = false
        return s
    }()

    private lazy var actionButton: UIButton = {
        var config = UIButton.Configuration.plain()
        config.title = "Cancel"
        let b = UIButton(configuration: config)
        b.addTarget(self, action: #selector(actionTapped), for: .touchUpInside)
        b.translatesAutoresizingMaskIntoConstraints = false
        return b
    }()

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor.black.withAlphaComponent(0.4)
        setupLayout()
        spinner.startAnimating()
        processSharedItems()
    }

    private func setupLayout() {
        view.addSubview(containerView)
        [appLabel, iconLabel, statusLabel, spinner, actionButton].forEach { containerView.addSubview($0) }

        NSLayoutConstraint.activate([
            containerView.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            containerView.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            containerView.widthAnchor.constraint(equalToConstant: 280),

            appLabel.topAnchor.constraint(equalTo: containerView.topAnchor, constant: 20),
            appLabel.leadingAnchor.constraint(equalTo: containerView.leadingAnchor, constant: 16),
            appLabel.trailingAnchor.constraint(equalTo: containerView.trailingAnchor, constant: -16),

            iconLabel.topAnchor.constraint(equalTo: appLabel.bottomAnchor, constant: 16),
            iconLabel.centerXAnchor.constraint(equalTo: containerView.centerXAnchor),

            spinner.topAnchor.constraint(equalTo: iconLabel.bottomAnchor, constant: 16),
            spinner.centerXAnchor.constraint(equalTo: containerView.centerXAnchor),

            statusLabel.topAnchor.constraint(equalTo: spinner.bottomAnchor, constant: 12),
            statusLabel.leadingAnchor.constraint(equalTo: containerView.leadingAnchor, constant: 16),
            statusLabel.trailingAnchor.constraint(equalTo: containerView.trailingAnchor, constant: -16),

            actionButton.topAnchor.constraint(equalTo: statusLabel.bottomAnchor, constant: 20),
            actionButton.centerXAnchor.constraint(equalTo: containerView.centerXAnchor),
            actionButton.bottomAnchor.constraint(equalTo: containerView.bottomAnchor, constant: -12),
        ])
    }

    private func processSharedItems() {
        guard let item = extensionContext?.inputItems.first as? NSExtensionItem,
              let provider = item.attachments?.first else {
            showError("No file received."); return
        }

        if provider.hasItemConformingToTypeIdentifier(UTType.pdf.identifier) {
            provider.loadFileRepresentation(forTypeIdentifier: UTType.pdf.identifier) { [weak self] url, error in
                DispatchQueue.main.async { self?.handleFile(at: url, error: error, kind: .pdf) }
            }
        } else if provider.hasItemConformingToTypeIdentifier(kDocxUTI) {
            provider.loadFileRepresentation(forTypeIdentifier: kDocxUTI) { [weak self] url, error in
                DispatchQueue.main.async { self?.handleFile(at: url, error: error, kind: .docx) }
            }
        } else {
            // Fallback: load as generic file, detect by extension
            let fallbackUTI = "public.data"
            guard provider.hasItemConformingToTypeIdentifier(fallbackUTI) else {
                showError("Unsupported file type.\nShare a PDF or Word (.docx) file."); return
            }
            provider.loadFileRepresentation(forTypeIdentifier: fallbackUTI) { [weak self] url, error in
                DispatchQueue.main.async {
                    guard let url else { self?.showError("Could not load file."); return }
                    switch url.pathExtension.lowercased() {
                    case "pdf":  self?.handleFile(at: url, error: nil, kind: .pdf)
                    case "docx": self?.handleFile(at: url, error: nil, kind: .docx)
                    default:     self?.showError("Unsupported file type.\nShare a PDF or Word (.docx) file.")
                    }
                }
            }
        }
    }

    private enum FileKind { case pdf, docx }

    private func handleFile(at url: URL?, error: Error?, kind: FileKind) {
        guard let url else { showError(error?.localizedDescription ?? "Could not load file."); return }
        guard let data = try? Data(contentsOf: url) else { showError("Could not read the file."); return }

        let filename = url.deletingPathExtension().lastPathComponent

        switch kind {
        case .pdf:
            guard let result = PDFExtractor.extract(from: data) else {
                showError("No text found in PDF.\nMake sure it is not a scanned image."); return
            }
            savePending(title: result.title.isEmpty ? filename : result.title, body: result.body)
        case .docx:
            guard let result = DocxExtractor.extract(from: data) else {
                showError("Could not extract text from Word file."); return
            }
            savePending(title: result.title.isEmpty ? filename : result.title, body: result.body)
        }
    }

    private func savePending(title: String, body: String) {
        guard let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: kAppGroupID) else {
            showError("App Group not configured.\nCheck Signing & Capabilities."); return
        }
        let pendingDir = container.appendingPathComponent("pending", isDirectory: true)
        try? FileManager.default.createDirectory(at: pendingDir, withIntermediateDirectories: true)

        let id = UUID().uuidString
        let item = PendingImport(id: id, title: title, body: body,
                                 addedAt: ISO8601DateFormatter().string(from: Date()))
        guard let data = try? JSONEncoder().encode(item) else { showError("Encoding failed."); return }

        do {
            try data.write(to: pendingDir.appendingPathComponent("\(id).json"), options: [.atomic])
            showSuccess(title: title)
        } catch {
            showError("Save failed: \(error.localizedDescription)")
        }
    }

    private func showSuccess(title: String) {
        spinner.stopAnimating()
        iconLabel.text = "✅"
        statusLabel.text = "\"\(title)\"\nadded to Pockast"
        actionButton.setTitle("Done", for: .normal)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) { [weak self] in
            self?.extensionContext?.completeRequest(returningItems: nil)
        }
    }

    private func showError(_ message: String) {
        spinner.stopAnimating()
        iconLabel.text = "⚠️"
        statusLabel.text = message
        actionButton.setTitle("Close", for: .normal)
    }

    @objc private func actionTapped() {
        extensionContext?.cancelRequest(withError: NSError(domain: "com.pockast", code: 0))
    }
}
