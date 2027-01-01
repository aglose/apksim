@_exported import UIKit
@_exported import DeveloperToolsSupport
import Foundation

extension UIColor {
  public convenience init(resource: ColorResource) {
    let (name, bundle) = resource._apx
    guard UIColor(named: name, in: bundle, compatibleWith: nil) != nil else {
      fatalError("there is no color \"\(name)\" in \(bundle.bundlePath)")
    }
    self.init(named: name, in: bundle, compatibleWith: nil)!
  }
}

extension UIImage {
  public convenience init(resource: ImageResource) {
    let (name, bundle) = resource._apx
    guard UIImage(named: name, in: bundle, compatibleWith: nil) != nil else {
      fatalError("there is no image \"\(name)\" in \(bundle.bundlePath)")
    }
    self.init(named: name, in: bundle, compatibleWith: nil)!
  }
}
