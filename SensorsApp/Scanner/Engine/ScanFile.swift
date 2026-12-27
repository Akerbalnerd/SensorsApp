import Foundation

enum ScanSensor: String, Sendable, CaseIterable, Identifiable {
    case front, back

    var id: Self { self }
}

enum ScanFileError: Error {
    case unreadable
}

/// Reads and writes scans. Files are in millimeters, which is what 3D printing software expects.
enum ScanFile {
    struct Header: Equatable {
        var sensor: ScanSensor
        /// The scale correction that is already part of the file.
        var scale: Float
        var vertexCount = 0
        var triangleCount = 0
    }

    private static let vertexBytes = 27
    private static let triangleBytes = 13

    // MARK: PLY

    /// Binary PLY with colors. Scans are also stored this way.
    static func ply(_ mesh: ScanMesh, sensor: ScanSensor, scale: Float) -> Data {
        let header = """
            ply
            format binary_little_endian 1.0
            comment SensorsApp scan
            comment units mm
            comment sensor \(sensor.rawValue)
            comment scale \(scale)
            element vertex \(mesh.positions.count)
            property float x
            property float y
            property float z
            property float nx
            property float ny
            property float nz
            property uchar red
            property uchar green
            property uchar blue
            element face \(mesh.triangleCount)
            property list uchar int vertex_indices
            end_header

            """
        var data = Data(header.utf8)
        let start = data.count
        data.count += mesh.positions.count * vertexBytes + mesh.triangleCount * triangleBytes
        data.withUnsafeMutableBytes { bytes in
            var offset = start
            for i in mesh.positions.indices {
                write(mesh.positions[i] * 1000, to: bytes, at: offset)
                write(mesh.normals[i], to: bytes, at: offset + 12)
                bytes[offset + 24] = mesh.colors[i].x
                bytes[offset + 25] = mesh.colors[i].y
                bytes[offset + 26] = mesh.colors[i].z
                offset += vertexBytes
            }
            for i in stride(from: 0, to: mesh.indices.count, by: 3) {
                bytes[offset] = 3
                for corner in 0..<3 {
                    bytes.storeBytes(of: mesh.indices[i + corner].littleEndian, toByteOffset: offset + 1 + corner * 4, as: UInt32.self)
                }
                offset += triangleBytes
            }
        }
        return data
    }

    /// Reads the start of a scan file. `bodyStart` is where the vertices begin.
    static func header(of data: Data) throws -> (header: Header, bodyStart: Int) {
        guard let end = data.prefix(2000).range(of: Data("end_header\n".utf8)),
              let text = String(data: data[data.startIndex..<end.lowerBound], encoding: .utf8) else { throw ScanFileError.unreadable }
        var header = Header(sensor: .front, scale: 1)
        for line in text.split(separator: "\n") {
            let words = line.split(separator: " ")
            guard words.count == 3 else { continue }
            switch (words[0], words[1]) {
            case ("comment", "sensor"): header.sensor = ScanSensor(rawValue: String(words[2])) ?? .front
            case ("comment", "scale"): header.scale = Float(words[2]) ?? 1
            case ("element", "vertex"): header.vertexCount = Int(words[2]) ?? 0
            case ("element", "face"): header.triangleCount = Int(words[2]) ?? 0
            default: break
            }
        }
        guard text.contains("comment SensorsApp scan"), header.vertexCount >= 0, header.triangleCount >= 0 else {
            throw ScanFileError.unreadable
        }
        return (header, end.upperBound - data.startIndex)
    }

    static func readPLY(_ data: Data) throws -> (header: Header, mesh: ScanMesh) {
        let (header, start) = try header(of: data)
        guard data.count - start == header.vertexCount * vertexBytes + header.triangleCount * triangleBytes else {
            throw ScanFileError.unreadable
        }
        var mesh = ScanMesh()
        mesh.positions.reserveCapacity(header.vertexCount)
        mesh.normals.reserveCapacity(header.vertexCount)
        mesh.colors.reserveCapacity(header.vertexCount)
        mesh.indices.reserveCapacity(header.triangleCount * 3)
        try data.withUnsafeBytes { bytes in
            var offset = start
            for _ in 0..<header.vertexCount {
                mesh.positions.append(readVector(bytes, at: offset) / 1000)
                mesh.normals.append(readVector(bytes, at: offset + 12))
                mesh.colors.append(SIMD4(bytes[offset + 24], bytes[offset + 25], bytes[offset + 26], 255))
                offset += vertexBytes
            }
            for _ in 0..<header.triangleCount {
                for corner in 0..<3 {
                    let index = UInt32(littleEndian: bytes.loadUnaligned(fromByteOffset: offset + 1 + corner * 4, as: UInt32.self))
                    guard index < header.vertexCount else { throw ScanFileError.unreadable }
                    mesh.indices.append(index)
                }
                offset += triangleBytes
            }
        }
        return (header, mesh)
    }

    // MARK: STL

    /// Binary STL, which has no colors.
    static func stl(_ mesh: ScanMesh) -> Data {
        var data = Data(count: 84 + mesh.triangleCount * 50)
        data.withUnsafeMutableBytes { bytes in
            bytes.storeBytes(of: UInt32(mesh.triangleCount).littleEndian, toByteOffset: 80, as: UInt32.self)
            var offset = 84
            for i in stride(from: 0, to: mesh.indices.count, by: 3) {
                let corners = (0..<3).map { (corner: Int) -> SIMD3<Float> in mesh.positions[Int(mesh.indices[i + corner])] * 1000 }
                write((corners[1] - corners[0]).cross(corners[2] - corners[0]).normalized, to: bytes, at: offset)
                for corner in 0..<3 { write(corners[corner], to: bytes, at: offset + 12 + corner * 12) }
                offset += 50
            }
        }
        return data
    }

    // MARK: Bytes

    private static func write(_ v: SIMD3<Float>, to bytes: UnsafeMutableRawBufferPointer, at offset: Int) {
        for i in 0..<3 { bytes.storeBytes(of: v[i].bitPattern.littleEndian, toByteOffset: offset + i * 4, as: UInt32.self) }
    }

    private static func readVector(_ bytes: UnsafeRawBufferPointer, at offset: Int) -> SIMD3<Float> {
        func value(_ i: Int) -> Float {
            Float(bitPattern: UInt32(littleEndian: bytes.loadUnaligned(fromByteOffset: offset + i * 4, as: UInt32.self)))
        }
        return SIMD3(value(0), value(1), value(2))
    }
}
