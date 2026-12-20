import UniformTypeIdentifiers
import UIKit

final class ShareViewController: UIViewController {
  override func viewDidAppear(_ animated: Bool) {
    super.viewDidAppear(animated)
    extractSharedText()
  }

  private func extractSharedText() {
    let items = extensionContext?.inputItems as? [NSExtensionItem] ?? []
    let providers = items.flatMap { $0.attachments ?? [] }
    let urlProvider = providers.first { $0.hasItemConformingToTypeIdentifier(UTType.url.identifier) }
    let textProvider = providers.first { $0.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) }
    let provider = urlProvider ?? textProvider
    let type = urlProvider == nil ? UTType.plainText.identifier : UTType.url.identifier
    provider?.loadItem(forTypeIdentifier: type, options: nil) { [weak self] item, _ in
      let text: String?
      if let url = item as? URL {
        text = url.absoluteString
      } else if let value = item as? String {
        text = value
      } else {
        text = nil
      }
      guard let text, !text.isEmpty else {
        self?.finish()
        return
      }
      UserDefaults(suiteName: "group.com.reeder.reeder")?.set(
        ["kind": "share", "text": text], forKey: "pendingIncomingShare")
      self?.finish()
    }
  }

  private func finish() {
    DispatchQueue.main.async { [weak self] in
      guard let self else { return }
      if let url = URL(string: "reeder://incoming-share") {
        self.extensionContext?.open(url) { _ in
          self.extensionContext?.completeRequest(returningItems: nil)
        }
      } else {
        self.extensionContext?.completeRequest(returningItems: nil)
      }
    }
  }
}
