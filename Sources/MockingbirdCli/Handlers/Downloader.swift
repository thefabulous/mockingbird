import ArgumentParser
import Foundation
import MockingbirdCommon
import MockingbirdGenerator
import PathKit
import ZIPFoundation

enum AssetBundleType: String, ExpressibleByArgument, CustomStringConvertible {
  case starterPack = "starter-pack"
  
  var description: String {
    switch self {
    case .starterPack: return "Starter supporting source files."
    }
  }
  
  var fileName: String {
    switch self {
    case .starterPack: return "MockingbirdSupport.zip"
    }
  }
  
  func getURL(template: String) -> URL? {
    return URL(string: template
      .replacingOccurrences(of: "<VERSION>", with: mockingbirdVersion.shortString)
      .replacingOccurrences(of: "<FILE>", with: fileName))
  }
}

struct Downloader {
  struct Configuration {
    let assetBundleType: AssetBundleType
    let outputPath: Path
    let urlTemplate: String
    let overwrite: Bool
    let urlSession: URLSession
    
    init(assetBundleType: AssetBundleType,
         outputPath: Path,
         urlTemplate: String,
         overwrite: Bool = false,
         urlSession: URLSession = URLSession(configuration: .ephemeral)) {
      self.assetBundleType = assetBundleType
      self.outputPath = outputPath
      self.urlTemplate = urlTemplate
      self.overwrite = overwrite
      self.urlSession = urlSession
    }
  }
  
  enum Error: LocalizedError {
    case validationFailed(_ message: String)
    case downloadFailed(_ message: String)
    case corruptBundle(_ message: String)
    
    var errorDescription: String? {
      switch self {
      case .validationFailed(let message),
           .downloadFailed(let message),
           .corruptBundle(let message):
        return message
      }
    }
  }
  
  enum Constants {
    static let excludedAssetRootDirectories: Set<String> = [
      "__MACOSX",
    ]
    static let excludedAssetFileNames: Set<String> = [
      ".DS_Store",
    ]
  }
  
  let config: Configuration
  
  init(config: Configuration) {
    self.config = config
  }
  
  func download() throws {
    guard let downloadURL = config.assetBundleType.getURL(template: config.urlTemplate) else {
      throw Error.validationFailed("Invalid URL template \(config.urlTemplate)")
    }
    switch downloadAssetBundle(at: downloadURL) {
    case .success(let fileURL):
      guard let archive = Archive(url: fileURL, accessMode: .read) else {
        throw Error.corruptBundle("Downloaded asset bundle is corrupt")
      }
      try extractAssetBundle(archive, to: config.outputPath)
    case .failure(let error):
      throw error
    }
  }
  
  private func downloadAssetBundle(at url: URL) -> Result<URL, Error> {
    let semaphore = DispatchSemaphore(value: 0)
    var result: Result<URL, Error>?
    config.urlSession.downloadTask(with: url) { (url, _, error) in
      if let fileURL = url {
        result = .success(fileURL)
      } else if let error = error {
        result = .failure(.downloadFailed(error.localizedDescription))
      } else {
        result = .failure(.downloadFailed("Missing path to downloaded asset bundle"))
      }
      semaphore.signal()
    }.resume()
    semaphore.wait()
    return result!
  }
  
  private func extractAssetBundle(_ archive: Archive, to path: Path) throws {
    let basePath = path.absolute()
    // Containment is meaningless for the filesystem root: every absolute entry would be "inside".
    let normalizedBase = basePath.normalize().string
    guard normalizedBase != "/" else {
      throw Error.validationFailed("Refusing to extract the asset bundle into the filesystem root; choose another output directory")
    }
    let basePrefix = normalizedBase + "/"
    for entry in archive {
      let entryPath = Path(entry.path)
      guard
        let firstComponent = entryPath.components.first,
        !Constants.excludedAssetRootDirectories.contains(firstComponent)
      else {
        log("Skipping asset bundle entry due to excluded root directory at \(entryPath)")
        continue
      }
      guard !Constants.excludedAssetFileNames.contains(entryPath.lastComponent) else {
        log("Skipping asset bundle entry due to excluded file name at \(entryPath)")
        continue
      }
      
      // Symlink entries can chain out of the output directory ("s" -> ".", then "esc" -> "s/../x"),
      // and later entries are written through them. ZIPFoundation checks each link target by text
      // only, so the asset bundle does not get symlinks.
      guard entry.type != .symlink else {
        log("Skipping asset bundle symlink entry at \(entryPath)", type: .warn)
        continue
      }

      // Reject entries that resolve outside the output directory ("../", absolute paths):
      // the archive library extracts to whatever URL it is given (GHSA-c2cc-3569-6jh2).
      let destinationPath = (basePath + entryPath).normalize()
      guard destinationPath.string.hasPrefix(basePrefix) else {
        log("Skipping asset bundle entry outside the output directory at \(entryPath)")
        continue
      }
      if destinationPath.exists {
        if !config.overwrite {
          log("Not overwriting existing contents at \(entryPath)")
          continue
        } else {
          log("Overwriting existing contents at \(entryPath)")
        }
      }
      
      _ = try archive.extract(entry, to: destinationPath.url)
    }
  }
}
