//
//  JobStatus.swift
//  Pockast
//

import Foundation
import SwiftUI

enum JobStatus: String, Codable {
    case pending
    case extracting     // fetching + cleaning text
    case converting     // TTS in progress
    case done
    case failed

    var displayName: String {
        switch self {
        case .pending:    return "Pending"
        case .extracting: return "Extracting"
        case .converting: return "Converting"
        case .done:       return "Ready"
        case .failed:     return "Failed"
        }
    }

    var tintColor: Color {
        switch self {
        case .pending:    return .gray
        case .extracting: return .blue
        case .converting: return .orange
        case .done:       return .green
        case .failed:     return .red
        }
    }

    var isActive: Bool {
        self == .extracting || self == .converting
    }
}
