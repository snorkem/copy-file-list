/// Compares names the way text recognition confuses them.
public enum LookAlike {
    /// Folds a name so that spellings text recognition cannot tell apart become equal.
    ///
    /// Case and spaces are dropped, the letter O becomes a zero, and the letters I and L and the
    /// vertical bar become a one. The Python tool folds the same characters except the bar, which
    /// is a mistake only Apple's text recognition makes.
    public static func key(_ name: String) -> String {
        var key = ""
        for character in name.uppercased() where !character.isWhitespace {
            switch character {
            case "O": key.append("0")
            case "I", "L", "|": key.append("1")
            default: key.append(character)
            }
        }
        return key
    }
}
