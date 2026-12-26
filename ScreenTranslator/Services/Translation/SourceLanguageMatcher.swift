import NaturalLanguage

enum SourceLanguageMatcher {
    static func isAlreadyTarget(_ text: String, target: TranslationTarget) -> Bool {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        let hypotheses = recognizer.languageHypotheses(withMaximum: 2)
        return (hypotheses[NLLanguage(rawValue: target.rawValue)] ?? 0) >= 0.9
    }
}
