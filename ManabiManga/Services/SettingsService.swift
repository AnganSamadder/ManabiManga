//
//  SettingsService.swift
//  ManabiManga
//
//  User preferences and settings management
//

import Foundation
import Combine

// MARK: - Protocol

protocol SettingsService {
    var popoverFontSize: PopoverFontSize { get set }
    var preferSystemDictionary: Bool { get set }
    var enableHaptics: Bool { get set }
    var maxHistoryEntries: Int { get set }
    
    var popoverFontSizePublisher: AnyPublisher<PopoverFontSize, Never> { get }
}

// MARK: - Font Size Options

enum PopoverFontSize: String, CaseIterable {
    case small
    case medium
    case large
    
    var baseFontSize: CGFloat {
        switch self {
        case .small: return 14
        case .medium: return 16
        case .large: return 18
        }
    }
    
    var displayName: String {
        switch self {
        case .small: return "Small"
        case .medium: return "Medium"
        case .large: return "Large"
        }
    }
}

// MARK: - Implementation

class SettingsServiceImpl: SettingsService, ObservableObject {
    
    private let defaults = UserDefaults.standard
    private let fontSizeSubject = CurrentValueSubject<PopoverFontSize, Never>(.medium)
    
    // MARK: - Keys
    
    private enum Keys {
        static let popoverFontSize = "popoverFontSize"
        static let preferSystemDictionary = "preferSystemDictionary"
        static let enableHaptics = "enableHaptics"
        static let maxHistoryEntries = "maxHistoryEntries"
    }
    
    // MARK: - Properties
    
    var popoverFontSize: PopoverFontSize {
        get {
            guard let rawValue = defaults.string(forKey: Keys.popoverFontSize),
                  let fontSize = PopoverFontSize(rawValue: rawValue) else {
                return .medium
            }
            return fontSize
        }
        set {
            defaults.set(newValue.rawValue, forKey: Keys.popoverFontSize)
            fontSizeSubject.send(newValue)
        }
    }
    
    var preferSystemDictionary: Bool {
        get {
            // Default to true if not set
            if defaults.object(forKey: Keys.preferSystemDictionary) == nil {
                return true
            }
            return defaults.bool(forKey: Keys.preferSystemDictionary)
        }
        set {
            defaults.set(newValue, forKey: Keys.preferSystemDictionary)
        }
    }
    
    var enableHaptics: Bool {
        get {
            // Default to true if not set
            if defaults.object(forKey: Keys.enableHaptics) == nil {
                return true
            }
            return defaults.bool(forKey: Keys.enableHaptics)
        }
        set {
            defaults.set(newValue, forKey: Keys.enableHaptics)
        }
    }
    
    var maxHistoryEntries: Int {
        get {
            let value = defaults.integer(forKey: Keys.maxHistoryEntries)
            return value > 0 ? value : 500 // Default to 500
        }
        set {
            defaults.set(newValue, forKey: Keys.maxHistoryEntries)
        }
    }
    
    var popoverFontSizePublisher: AnyPublisher<PopoverFontSize, Never> {
        fontSizeSubject.eraseToAnyPublisher()
    }
    
    // MARK: - Initialization
    
    init() {
        // Initialize the subject with current value
        fontSizeSubject.send(popoverFontSize)
    }
}
