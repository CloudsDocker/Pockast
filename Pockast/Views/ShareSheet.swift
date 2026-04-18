//
//  ShareSheet.swift
//  Pockast
//
//  SwiftUI wrapper over UIActivityViewController so job rows can present the
//  system share sheet for a .m4a file.
//

import SwiftUI
import UIKit

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uvc: UIActivityViewController, context: Context) {}
}
