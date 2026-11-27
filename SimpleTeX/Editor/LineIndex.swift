import Foundation

/// UTF-16 offsets of the start of every line, for fast offset ⇄ line lookups.
nonisolated struct LineIndex: Sendable {
    private(set) var starts: [Int] = [0]
    private(set) var length = 0

    init(_ string: NSString = "") {
        rebuild(string)
    }

    mutating func rebuild(_ string: NSString) {
        length = string.length
        var result = [0]
        result.reserveCapacity(length / 40 + 1)
        let chunk = 4096
        var buffer = [unichar](repeating: 0, count: chunk)
        var location = 0
        while location < length {
            let count = min(chunk, length - location)
            buffer.withUnsafeMutableBufferPointer { ptr in
                string.getCharacters(ptr.baseAddress!, range: NSRange(location: location, length: count))
            }
            for k in 0..<count where buffer[k] == 0x0A {
                result.append(location + k + 1)
            }
            location += count
        }
        starts = result
    }

    var lineCount: Int { starts.count }

    /// 0-based line containing `offset`.
    func line(at offset: Int) -> Int {
        var low = 0, high = starts.count - 1
        while low < high {
            let mid = (low + high + 1) / 2
            if starts[mid] <= offset { low = mid } else { high = mid - 1 }
        }
        return low
    }

    /// Range of a 0-based line, excluding its newline.
    func range(ofLine line: Int) -> NSRange {
        let clamped = max(0, min(line, starts.count - 1))
        let start = starts[clamped]
        let end = clamped + 1 < starts.count ? starts[clamped + 1] - 1 : length
        return NSRange(location: start, length: max(0, end - start))
    }
}
