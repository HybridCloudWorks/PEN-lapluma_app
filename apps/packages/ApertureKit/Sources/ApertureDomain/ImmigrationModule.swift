/// Names for codes defined in `immigration.json`, for the demo data and the tests that use
/// them. The module file stays the only place their labels and behavior are written.
extension Relationship.Kind {
    public static let petitionerFor = Self(rawValue: "PETITIONER_FOR")
    public static let beneficiaryOf = Self(rawValue: "BENEFICIARY_OF")
    public static let sponsorFor = Self(rawValue: "SPONSOR_FOR")
    public static let derivativeOf = Self(rawValue: "DERIVATIVE_OF")
}

extension DocumentClass {
    public static let immigrationIssued = Self(rawValue: "IMMIGRATION_ISSUED")
    /// An opened I-693 is visible only to explain the problem; it is never read.
    public static let openedMedicalExam = Self(rawValue: "OPENED_MEDICAL_EXAM")
    /// Form I-693 arrives in a sealed envelope; opening it invalidates it (C-06).
    public static let sealedMedical = Self(rawValue: "SEALED_MEDICAL")
}
