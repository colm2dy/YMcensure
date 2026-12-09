import Foundation

/// Скачивает объединённую базу замен (list_v2.json) и хранит последнюю удачную копию на диске.
final class CensorList {
    static let url = URL(string: "https://raw.githubusercontent.com/colm2dy/YMcensure/refs/heads/main/merged_list_v2.json")!

    private let cacheURL: URL = {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        return dir.appendingPathComponent("list_v2.json")
    }()

    /// Текст списка: свежий или из кэша
    private(set) var text: String?

    init() {
        text = try? String(contentsOf: cacheURL, encoding: .utf8)
    }

    func refresh(completion: @escaping (Bool) -> Void) {
        var request = URLRequest(url: Self.url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 60)
        request.setValue("YMcensure-iOS", forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: request) { [weak self] data, response, _ in
            guard let self = self,
                  let data = data,
                  (response as? HTTPURLResponse)?.statusCode == 200,
                  let string = String(data: data, encoding: .utf8),
                  !string.isEmpty else {
                DispatchQueue.main.async { completion(false) }
                return
            }
            try? data.write(to: self.cacheURL, options: .atomic)
            DispatchQueue.main.async {
                self.text = string
                completion(true)
            }
        }.resume()
    }
}
