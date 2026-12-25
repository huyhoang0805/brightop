import Foundation

/// Looks up interface text. The English text is the key, translations live in Resources/*.lproj,
/// and anything untranslated shows in English.
public func L(_ key: String.LocalizationValue) -> String { String(localized: key) }
