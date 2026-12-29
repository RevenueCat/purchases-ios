//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//

import RevenueCatUI
import SwiftUI

struct KeyboardSheetFixture: UIViewControllerRepresentable {

    func makeUIViewController(context: Context) -> UIViewController {
        let host = UIViewController()
        let input = UITextField()
        input.placeholder = "App input"
        let hide = UIButton(type: .system)
        hide.setTitle("End input", for: .normal)
        hide.addAction(UIAction { _ in input.resignFirstResponder() }, for: .touchUpInside)
        let show = UIButton(type: .system)
        show.setTitle("Present sheet", for: .normal)
        show.addAction(UIAction { [weak host] _ in
            let sheet = PaywallViewController(
                offering: PaywallFixture.spokenTextAndLinks.offering,
                performPurchaseWithContext: { _ in (userCancelled: true, error: nil) },
                performRestore: { (success: false, error: nil) }
            )
            if ProcessInfo.processInfo.environment["PRELOAD_PAYWALL_VIEW"] == "1" {
                sheet.loadViewIfNeeded()
            }
            sheet.modalPresentationStyle = .pageSheet
            host?.present(sheet, animated: true) {
                guard let content = sheet.children.first?.view else { return }
                let field = UIHostingConfiguration {
                    TextField("Sheet input", text: .constant("")).textFieldStyle(.roundedBorder)
                }.makeContentView()
                field.translatesAutoresizingMaskIntoConstraints = false
                content.addSubview(field)
                NSLayoutConstraint.activate([
                    field.centerXAnchor.constraint(equalTo: content.centerXAnchor),
                    field.widthAnchor.constraint(equalToConstant: 240),
                    field.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -80)
                ])
            }
        }, for: .touchUpInside)
        let stack = UIStackView(arrangedSubviews: [input, hide, show])
        stack.axis = .vertical
        stack.spacing = 20
        stack.frame = CGRect(x: 80, y: 80, width: 240, height: 180)
        host.view.addSubview(stack)
        return host
    }

    func updateUIViewController(_ controller: UIViewController, context: Context) {}

}
