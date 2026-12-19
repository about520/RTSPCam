import SwiftUI

/// 局域网设备发现页：扫描后列出设备，点击进入添加流程。
struct DiscoveryView: View {
    @EnvironmentObject private var store: CameraStore
    @Environment(\.dismiss) private var dismiss
    @StateObject private var discovery = DiscoveryService()

    var body: some View {
        NavigationStack {
            List {
                Section {
                    statusRow
                }
                if !discovery.devices.isEmpty {
                    Section("发现 \(discovery.devices.count) 台设备") {
                        ForEach(discovery.devices) { device in
                            NavigationLink(value: device) {
                                deviceRow(device)
                            }
                        }
                    }
                }
            }
            .navigationTitle("发现局域网设备")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(discovery.isScanning ? "扫描中…" : "重新扫描") {
                        discovery.scan()
                    }
                    .disabled(discovery.isScanning)
                }
            }
            .navigationDestination(for: DiscoveredDevice.self) { device in
                DeviceProvisionView(device: device)
            }
            .onAppear {
                discovery.scanIfNeeded()
            }
        }
    }

    private var statusRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                if discovery.isScanning {
                    ProgressView()
                } else {
                    Image(systemName: "dot.radiowaves.left.and.right")
                        .foregroundStyle(.secondary)
                }
                Text(discovery.summary)
                    .font(.subheadline)
            }
            if discovery.isScanning && discovery.totalCount > 0 {
                ProgressView(value: discovery.progress)
                Text("已探测 \(discovery.scannedCount) / \(discovery.totalCount) 个地址")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }

    private func deviceRow(_ device: DiscoveredDevice) -> some View {
        HStack(spacing: 12) {
            Image(systemName: device.isONVIF ? "video.fill" : "video")
                .foregroundStyle(Color.accentColor)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 3) {
                Text(device.displayName)
                    .font(.body.weight(.medium))
                Text(subtitle(for: device))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if isAdded(device) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            }
        }
        .padding(.vertical, 2)
    }

    private func subtitle(for device: DiscoveredDevice) -> String {
        var parts: [String] = [device.ip]
        if !device.rtspPorts.isEmpty {
            parts.append("RTSP " + device.rtspPorts.map(String.init).joined(separator: "/"))
        }
        if device.isONVIF {
            parts.append("ONVIF")
        }
        if device.rtspPorts.isEmpty && !device.isONVIF {
            parts.append("端口待确认")
        }
        return parts.joined(separator: " · ")
    }

    private func isAdded(_ device: DiscoveredDevice) -> Bool {
        store.cameras.contains { $0.host == device.ip }
    }
}
