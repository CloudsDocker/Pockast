import PDFKit

enum PDFExtractor {

    struct Result {
        let title: String
        let body: String
    }

    /// Extract plain text from a PDF file's raw Data.
    /// Returns nil if the PDF is unreadable or contains no extractable text (e.g., scanned image PDF).
    static func extract(from data: Data) -> Result? {
        guard let document = PDFDocument(data: data) else { return nil }

        var text = ""
        for pageIndex in 0 ..< document.pageCount {
            if let page = document.page(at: pageIndex) {
                text += page.string ?? ""
                text += "\n\n"
            }
        }

        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { return nil }

        let title = (document.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String) ?? ""
        return Result(title: title, body: body)
    }
}
