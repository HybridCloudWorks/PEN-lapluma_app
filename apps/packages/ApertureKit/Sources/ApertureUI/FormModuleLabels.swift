import ApertureDomain
import Foundation

// Shared codes are named in this package's string files; a module names its own codes in
// its file (ADR-021). These are the one place that knows which is which.

extension Relationship.Kind {
    public func displayName(locale: Locale = AperturePreferredLocale()) -> String {
        FormModuleRegistry.bundled.relationship(self)?.label.text(for: locale.identifier)
            ?? ApertureString(String.LocalizationValue(localizationKey), locale: locale)
    }
}

extension DocumentClass {
    /// A type this build has no name for reads as "Other document", never as its code.
    public func displayName(locale: Locale = AperturePreferredLocale()) -> String {
        if let label = FormModuleRegistry.bundled.documentType(self)?.label {
            return label.text(for: locale.identifier)
        }
        let known = DocumentClass.shared.contains(self) ? self : .other
        return ApertureString(String.LocalizationValue(known.localizationKey), locale: locale)
    }

    /// Why the document is not read and what to do about it. Nil for types that are read.
    public func handlingNotice(locale: Locale = AperturePreferredLocale()) -> String? {
        guard refusesExtractionByPolicy else { return nil }
        if let notice = FormModuleRegistry.bundled.documentType(self)?.notice {
            return notice.text(for: locale.identifier)
        }
        return ApertureString(
            isOpaqueByPolicy ? "document.sealed.notice" : "document.notRead.notice", locale: locale
        )
    }
}
