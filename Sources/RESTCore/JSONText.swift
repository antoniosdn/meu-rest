import Foundation

/// Formata e colore JSON pelo texto, sem reordenar chaves nem mexer em números.
public enum JSONText {
    public static func isValid(_ s: String) -> Bool { (try? JSONSerialization.jsonObject(with: Data(s.utf8), options: .fragmentsAllowed)) != nil }

    /// Nulo quando o texto não parece um objeto ou lista JSON.
    public static func pretty(_ s: String) -> String? {
        let b = Array(s.trimmingCharacters(in: .whitespacesAndNewlines).utf8)
        guard let f = b.first, f == 0x7B || f == 0x5B else { return nil }
        var o: [UInt8] = [], depth = 0, i = 0
        o.reserveCapacity(b.count * 2)
        func line() { o.append(10); o.append(contentsOf: repeatElement(32, count: depth * 2)) }
        while i < b.count {
            let c = b[i]
            switch c {
            case 0x22:
                o.append(c); i += 1
                while i < b.count, b[i] != 0x22 { if b[i] == 0x5C, i + 1 < b.count { o.append(b[i]); i += 1 }; o.append(b[i]); i += 1 }
                if i < b.count { o.append(0x22) }
            case 0x7B, 0x5B:
                var j = i + 1
                while j < b.count, [32, 9, 10, 13].contains(b[j]) { j += 1 }
                if j < b.count, b[j] == c + 2 { o.append(c); o.append(c + 2); i = j } else { o.append(c); depth += 1; line() }
            case 0x7D, 0x5D: depth -= 1; guard depth >= 0 else { return nil }; line(); o.append(c)
            case 0x2C: o.append(c); line()
            case 0x3A: o.append(c); o.append(32)
            case 32, 9, 10, 13: break
            default: o.append(c)
            }
            i += 1
        }
        return depth == 0 ? String(decoding: o, as: UTF8.self) : nil
    }

    public enum Kind: Sendable { case key, string, number, word }
    /// Trechos a colorir, em posições UTF-16.
    public static func spans(_ s: String) -> [(NSRange, Kind)] {
        let u = Array(s.utf16); var out: [(NSRange, Kind)] = [], i = 0
        while i < u.count {
            let c = u[i]
            if c == 0x22 {
                let a = i; i += 1
                while i < u.count, u[i] != 0x22 { i += u[i] == 0x5C ? 2 : 1 }
                i = min(i + 1, u.count)
                var j = i
                while j < u.count, u[j] == 32 || u[j] == 10 || u[j] == 9 { j += 1 }
                out.append((NSRange(location: a, length: i - a), j < u.count && u[j] == 0x3A ? .key : .string))
            } else if c == 0x2D || (0x30...0x39).contains(c) {
                let a = i
                while i < u.count, (0x30...0x39).contains(u[i]) || [0x2D, 0x2B, 0x2E, 0x45, 0x65].contains(u[i]) { i += 1 }
                out.append((NSRange(location: a, length: i - a), .number))
            } else if (0x61...0x7A).contains(c) {
                let a = i
                while i < u.count, (0x61...0x7A).contains(u[i]) { i += 1 }
                out.append((NSRange(location: a, length: i - a), .word))
            } else { i += 1 }
        }
        return out
    }
}
