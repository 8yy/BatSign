//
//  FetchService.swift
//  Loader
//
//  Created by samara on 14.03.2025.
//

import Foundation

// MARK: - Class
public class NBFetchService {
	/// Shared fetch policy with explicit cancellation and a bounded request lifetime.
	private let session: URLSession
	
	public enum NBFetchServiceError: Error, LocalizedError {
		case invalidURL
		case networkError(Error)
		case httpError(statusCode: Int, url: URL?)
		case noData
		case parsingError(Error)
		
		public var errorDescription: String? {
			switch self {
			case .invalidURL: "The URL is invalid."
			case .networkError(let error): "Network error: \(error.localizedDescription)"
			case .httpError(let statusCode, let url):
				if let host = url?.host {
					"The server at \(host) returned HTTP \(statusCode)."
				} else {
					"The server returned HTTP \(statusCode)."
				}
			case .noData: "No data received."
			case .parsingError(let error): "Failed to parse data: \(error.localizedDescription)"
			}
			}
			}

			public init(session: URLSession? = nil) {
			if let session {
				self.session = session
			} else {
				let configuration = URLSessionConfiguration.default
				configuration.timeoutIntervalForRequest = 20
				configuration.timeoutIntervalForResource = 45
				self.session = URLSession(configuration: configuration)
			}
		}
}

// MARK: - Class extension: fetch
extension NBFetchService {
	public func fetch<T: Decodable>(
		from urlString: String,
		completion: @escaping (Result<T, Error>) -> Void
	) {
		guard let url = URL(string: urlString) else {
			completion(.failure(NBFetchServiceError.invalidURL))
			return
		}
		
		fetch(from: url, completion: completion)
	}
	
	public func fetch<T: Decodable>(
		from url: URL,
		completion: @escaping (Result<T, Error>) -> Void
	) {
		_ = fetchCancellable(from: url, completion: completion)
	}

	/// Starts a fetch and returns its task so a time-limited background operation
	/// can cancel the underlying network request on expiration. Existing callers
	/// can keep using `fetch(from:completion:)` without managing a task handle.
	@discardableResult
	public func fetchCancellable<T: Decodable>(
		from url: URL,
		completion: @escaping (Result<T, Error>) -> Void
	) -> URLSessionDataTask {
		let task = session.dataTask(with: url) { data, response, error in
			// Prefer an HTTP refusal when the server supplied one, even if URLSession
			// also attaches a transport error to the failed exchange.
			if let response = response as? HTTPURLResponse,
				!(200...299).contains(response.statusCode) {
				completion(.failure(NBFetchServiceError.httpError(
					statusCode: response.statusCode,
					url: response.url ?? url
				)))
				return
			}
			if let error {
				completion(.failure(NBFetchServiceError.networkError(error)))
				return
			}

			guard let data, !data.isEmpty else {
				completion(.failure(NBFetchServiceError.noData))
				return
			}

			do {
				let decoder = JSONDecoder()
				let decodedData = try decoder.decode(T.self, from: data)
				completion(.success(decodedData))
			} catch {
				completion(.failure(NBFetchServiceError.parsingError(error)))
			}
		}
		task.resume()
		return task
	}
}
