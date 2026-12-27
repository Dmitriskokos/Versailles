/// "Continua", "continue", "resume" and "toca", said alone: go on with what is stopped. Which player that is, and whether there is one,
/// only the screen tells.
public extension FastPathEngine {
    func saysResumeAlone(_ transcript: Transcript) -> Bool {
        let words = MediaCommands.trimmingSoftTail(body(of: transcript).words)
        guard words.count == 1 else { return false }
        // In Portuguese "resume" asks for a summary.
        return ["continua", "continue", "toca"].contains(words[0]) || words[0] == "resume" && transcript.locale.hasPrefix("en")
    }

    /// A button that goes on with a form or a flow is on the screen: the same word asks for it.
    func seesAButtonThatGoesOn(on screen: AccessibilitySnapshot) -> Bool {
        !CommandGrammar.stepsForward(on: screen).isEmpty
    }
}
