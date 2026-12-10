import Foundation

public enum VivoError: LocalizedError {
    case bluetoothUnavailable(String)
    case deviceNotFound
    case multipleDevices
    case disconnected
    case busy
    case timeout(String)
    case transport(String)
    case invalidResponse(String)
    case rejected(UInt16, UInt8)
    case unverifiedModel(String)
    case modeMismatch(ANCMode, ANCMode)
    case changeUnconfirmed(String)

    public var errorDescription: String? {
        switch self {
        case .bluetoothUnavailable(let state): "蓝牙不可用（\(state)）"
        case .deviceNotFound: "未发现 vivo TWS Air3 Pro。请取出耳机并在 macOS 中连接音频。"
        case .multipleDevices: "发现多副 Air3 Pro，请用 list 查看 UUID，然后用 --device 选择。"
        case .disconnected: "耳机控制连接已断开"
        case .busy: "上一项耳机操作仍在进行"
        case .timeout(let stage): "等待\(stage)超时"
        case .transport(let detail): detail
        case .invalidResponse(let detail): detail
        case .rejected(let command, let status): "耳机拒绝命令 \(hex(command))（状态 \(status)）"
        case .unverifiedModel(let code): "型号 \(code) 未通过 Air3 Pro 写入校验"
        case .modeMismatch(let expected, let actual): "请求\(expected.title)，耳机返回\(actual.title)"
        case .changeUnconfirmed(let detail): "模式切换结果未确认。请先读取当前状态。\(detail)"
        }
    }
}
