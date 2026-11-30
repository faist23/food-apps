//
//  ShareSheet.swift
//  BiteLedger
//
//  Share sheet wrapper for UIActivityViewController. Used by Backup & Restore and the
//  History weekly recap. (Moved out of the removed DataExportView.)
//

import SwiftUI
import UIKit

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
