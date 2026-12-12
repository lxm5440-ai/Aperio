/* METADATA
{
    "api_version": "2.0.0",
    "name": "system_tools",
    "display_name": { "zh": "系统工具", "en": "System Tools" },
    "description": {
        "zh": "提供系统设置、应用管理、通知、位置、设备信息和蓝牙操作。",
        "en": "System settings, app management, notifications, location, device information, and Bluetooth operations."
    },
    "enabledByDefault": true,
    "category": "System",
    "tools": [
        { "name": "get_system_setting", "display": {"label": {"zh": "读取系统设置", "en": "Read system setting"}, "targetParameter": "setting"}, "description": { "zh": "获取系统设置。", "en": "Get a system setting." }, "parameters": [
            { "name": "setting", "description": { "zh": "设置名称。", "en": "Setting name." }, "type": "string", "required": true },
            { "name": "namespace", "description": { "zh": "命名空间：system、secure 或 global。", "en": "Namespace: system, secure, or global." }, "type": "string", "required": false }
        ] },
        { "name": "modify_system_setting", "display": {"label": {"zh": "修改系统设置", "en": "Change system setting"}, "icon": "edit", "targetParameter": "setting"}, "description": { "zh": "修改系统设置。", "en": "Modify a system setting." }, "parameters": [
            { "name": "setting", "description": { "zh": "设置名称。", "en": "Setting name." }, "type": "string", "required": true },
            { "name": "value", "description": { "zh": "设置值。", "en": "Setting value." }, "type": "string", "required": true },
            { "name": "namespace", "description": { "zh": "命名空间。", "en": "Setting namespace." }, "type": "string", "required": false }
        ] },
        { "name": "install_app", "display": {"label": {"zh": "安装应用", "en": "Install app"}, "icon": "package", "targetParameter": "path"}, "description": { "zh": "使用当前平台原生安装器安装应用包，返回授权、安装器打开或完成状态。", "en": "Install an application package through the native host and report permission, installer or completion state." }, "parameters": [
            { "name": "path", "description": { "zh": "当前设备上的安装包绝对路径。", "en": "Absolute installer package path on this device." }, "type": "string", "required": true }
        ] },
        { "name": "uninstall_app", "display": {"label": {"zh": "卸载应用", "en": "Uninstall app"}, "icon": "delete", "targetParameter": "package_name"}, "description": { "zh": "卸载应用。", "en": "Uninstall an app." }, "parameters": [
            { "name": "package_name", "description": { "zh": "list_installed_apps 返回的应用标识。", "en": "Application identifier returned by list_installed_apps." }, "type": "string", "required": true },
            { "name": "keep_data", "description": { "zh": "保留应用数据。", "en": "Keep application data." }, "type": "boolean", "required": false }
        ] },
        { "name": "list_installed_apps", "display": {"label": {"zh": "查看已安装应用", "en": "List installed apps"}, "icon": "package"}, "description": { "zh": "列出可用于启动、停止和卸载的应用标识；受系统可见性权限限制。", "en": "List application IDs usable for launch, stop and uninstall, subject to OS visibility permissions." }, "parameters": [
            { "name": "include_system_apps", "description": { "zh": "包含系统应用。", "en": "Include system apps." }, "type": "boolean", "required": false }
        ] },
        { "name": "start_app", "display": {"label": {"zh": "启动应用", "en": "Start app"}, "icon": "package", "targetParameter": "package_name"}, "description": { "zh": "启动应用。", "en": "Start an app." }, "parameters": [
            { "name": "package_name", "description": { "zh": "list_installed_apps 返回的应用标识。", "en": "Application identifier returned by list_installed_apps." }, "type": "string", "required": true },
            { "name": "activity", "description": { "zh": "可选 Activity。", "en": "Optional activity." }, "type": "string", "required": false }
        ] },
        { "name": "stop_app", "display": {"label": {"zh": "停止应用", "en": "Stop app"}, "icon": "package", "targetParameter": "package_name"}, "description": { "zh": "停止应用。", "en": "Stop an app." }, "parameters": [
            { "name": "package_name", "description": { "zh": "list_installed_apps 返回的应用标识。", "en": "Application identifier returned by list_installed_apps." }, "type": "string", "required": true }
        ] },
        { "name": "get_notifications", "display": {"label": {"zh": "读取通知", "en": "Read notifications"}, "icon": "notification"}, "description": { "zh": "获取设备通知。", "en": "Get device notifications." }, "parameters": [
            { "name": "limit", "description": { "zh": "最大条数。", "en": "Maximum number of entries." }, "type": "number", "required": false },
            { "name": "include_ongoing", "description": { "zh": "包含常驻通知。", "en": "Include ongoing notifications." }, "type": "boolean", "required": false }
        ] },
        { "name": "get_app_usage_time", "display": {"label": {"zh": "查看应用使用时长", "en": "Read app usage"}, "icon": "time", "targetParameter": "package_name"}, "description": { "zh": "查询系统授权可见的前台使用时长；没有记录或权限时返回明确错误。", "en": "Read authorized foreground usage history; report an error when history or permissions are unavailable." }, "parameters": [
            { "name": "package_name", "description": { "zh": "list_installed_apps 返回的应用标识。", "en": "Application identifier returned by list_installed_apps." }, "type": "string", "required": false },
            { "name": "since_hours", "description": { "zh": "统计时间范围，单位小时。", "en": "Lookback period in hours." }, "type": "number", "required": false },
            { "name": "limit", "description": { "zh": "最大返回条数。", "en": "Maximum number of entries." }, "type": "number", "required": false },
            { "name": "include_system_apps", "description": { "zh": "包含系统应用。", "en": "Include system apps." }, "type": "boolean", "required": false }
        ] },
        { "name": "get_device_location", "display": {"label": {"zh": "获取设备位置", "en": "Get device location"}}, "description": { "zh": "获取设备位置。", "en": "Get device location." }, "parameters": [
            { "name": "high_accuracy", "description": { "zh": "使用高精度模式。", "en": "Use high accuracy mode." }, "type": "boolean", "required": false },
            { "name": "timeout", "description": { "zh": "超时时间，单位秒。", "en": "Timeout in seconds." }, "type": "number", "required": false }
        ] },
        { "name": "request_bluetooth_permission", "display": {"label": {"zh": "申请蓝牙权限", "en": "Request Bluetooth permission"}}, "description": { "zh": "请求蓝牙权限。", "en": "Request Bluetooth permission." }, "parameters": [] },
        { "name": "get_bluetooth_state", "display": {"label": {"zh": "读取蓝牙状态", "en": "Read Bluetooth state"}}, "description": { "zh": "获取蓝牙状态。", "en": "Get Bluetooth state." }, "parameters": [] },
        { "name": "request_enable_bluetooth", "display": {"label": {"zh": "开启蓝牙", "en": "Enable Bluetooth"}}, "description": { "zh": "请求开启蓝牙。", "en": "Request Bluetooth to be enabled." }, "parameters": [] },
        { "name": "list_bluetooth_bonded_devices", "display": {"label": {"zh": "查看已配对蓝牙设备", "en": "List paired Bluetooth devices"}}, "description": { "zh": "列出已配对蓝牙设备。", "en": "List bonded Bluetooth devices." }, "parameters": [] },
        { "name": "scan_bluetooth_devices", "display": {"label": {"zh": "扫描蓝牙设备", "en": "Scan Bluetooth devices"}, "icon": "search"}, "description": { "zh": "扫描蓝牙设备。", "en": "Scan Bluetooth devices." }, "parameters": [
            { "name": "duration_ms", "description": { "zh": "扫描时长毫秒。", "en": "Scan duration in milliseconds." }, "type": "number", "required": false },
            { "name": "include_ble", "description": { "zh": "包含 BLE。", "en": "Include BLE." }, "type": "boolean", "required": false }
        ] },
        { "name": "bluetooth_connect", "display": {"label": {"zh": "连接蓝牙设备", "en": "Connect Bluetooth device"}, "targetParameter": "address"}, "description": { "zh": "连接经典蓝牙设备。", "en": "Connect to a classic Bluetooth device." }, "parameters": [
            { "name": "address", "description": { "zh": "蓝牙地址。", "en": "Bluetooth address." }, "type": "string", "required": true },
            { "name": "uuid", "description": { "zh": "RFCOMM UUID。", "en": "RFCOMM UUID." }, "type": "string", "required": false }
        ] },
        { "name": "bluetooth_listen", "display": {"label": {"zh": "监听蓝牙连接", "en": "Listen for Bluetooth connections"}, "targetParameter": "name"}, "description": { "zh": "监听经典蓝牙连接。", "en": "Listen for a classic Bluetooth connection." }, "parameters": [
            { "name": "name", "description": { "zh": "服务名。", "en": "Service name." }, "type": "string", "required": false },
            { "name": "uuid", "description": { "zh": "RFCOMM UUID。", "en": "RFCOMM UUID." }, "type": "string", "required": false }
        ] },
        { "name": "bluetooth_accept", "display": {"label": {"zh": "接受蓝牙连接", "en": "Accept Bluetooth connection"}, "targetParameter": "listener_session_id"}, "description": { "zh": "接受蓝牙连接。", "en": "Accept a Bluetooth connection." }, "parameters": [
            { "name": "listener_session_id", "description": { "zh": "监听会话 ID。", "en": "Listener session ID." }, "type": "string", "required": true },
            { "name": "timeout_ms", "description": { "zh": "等待毫秒数。", "en": "Wait time in milliseconds." }, "type": "number", "required": false }
        ] },
        { "name": "bluetooth_send", "display": {"label": {"zh": "发送蓝牙数据", "en": "Send Bluetooth data"}, "targetParameter": "session_id"}, "description": { "zh": "发送蓝牙数据。", "en": "Send Bluetooth data." }, "parameters": [
            { "name": "session_id", "description": { "zh": "会话 ID。", "en": "Session ID." }, "type": "string", "required": true },
            { "name": "text", "description": { "zh": "UTF-8 文本。", "en": "UTF-8 text." }, "type": "string", "required": false },
            { "name": "data_base64", "description": { "zh": "Base64 字节。", "en": "Base64 bytes." }, "type": "string", "required": false }
        ] },
        { "name": "bluetooth_read", "display": {"label": {"zh": "读取蓝牙数据", "en": "Read Bluetooth data"}, "targetParameter": "session_id"}, "description": { "zh": "读取蓝牙数据。", "en": "Read Bluetooth data." }, "parameters": [
            { "name": "session_id", "description": { "zh": "会话 ID。", "en": "Session ID." }, "type": "string", "required": true },
            { "name": "max_bytes", "description": { "zh": "最大字节数。", "en": "Maximum bytes." }, "type": "number", "required": false },
            { "name": "timeout_ms", "description": { "zh": "等待毫秒数。", "en": "Wait time in milliseconds." }, "type": "number", "required": false }
        ] },
        { "name": "bluetooth_send_and_read", "display": {"label": {"zh": "收发蓝牙数据", "en": "Exchange Bluetooth data"}, "targetParameter": "session_id"}, "description": { "zh": "发送并读取蓝牙数据。", "en": "Send and read Bluetooth data." }, "parameters": [
            { "name": "session_id", "description": { "zh": "会话 ID。", "en": "Session ID." }, "type": "string", "required": true },
            { "name": "text", "description": { "zh": "UTF-8 文本。", "en": "UTF-8 text." }, "type": "string", "required": false },
            { "name": "data_base64", "description": { "zh": "Base64 字节。", "en": "Base64 bytes." }, "type": "string", "required": false },
            { "name": "max_bytes", "description": { "zh": "最大字节数。", "en": "Maximum bytes." }, "type": "number", "required": false },
            { "name": "timeout_ms", "description": { "zh": "等待毫秒数。", "en": "Wait time in milliseconds." }, "type": "number", "required": false }
        ] },
        { "name": "bluetooth_close", "display": {"label": {"zh": "关闭蓝牙连接", "en": "Close Bluetooth connection"}, "targetParameter": "session_id"}, "description": { "zh": "关闭蓝牙会话。", "en": "Close a Bluetooth session." }, "parameters": [
            { "name": "session_id", "description": { "zh": "会话 ID。", "en": "Session ID." }, "type": "string", "required": true }
        ] },
        { "name": "bluetooth_ble_connect", "display": {"label": {"zh": "连接 BLE 设备", "en": "Connect BLE device"}, "targetParameter": "address"}, "description": { "zh": "连接 BLE 设备。", "en": "Connect to a BLE device." }, "parameters": [
            { "name": "address", "description": { "zh": "蓝牙地址。", "en": "Bluetooth address." }, "type": "string", "required": true },
            { "name": "auto_connect", "description": { "zh": "使用自动连接。", "en": "Use auto-connect." }, "type": "boolean", "required": false }
        ] },
        { "name": "bluetooth_ble_discover_services", "display": {"label": {"zh": "发现 BLE 服务", "en": "Discover BLE services"}, "icon": "search", "targetParameter": "session_id"}, "description": { "zh": "发现 BLE 服务。", "en": "Discover BLE services." }, "parameters": [
            { "name": "session_id", "description": { "zh": "BLE 会话 ID。", "en": "BLE session ID." }, "type": "string", "required": true },
            { "name": "timeout_ms", "description": { "zh": "等待毫秒数。", "en": "Wait time in milliseconds." }, "type": "number", "required": false }
        ] },
        { "name": "bluetooth_ble_read_characteristic", "display": {"label": {"zh": "读取 BLE 特征", "en": "Read BLE characteristic"}, "targetParameter": "characteristic_uuid"}, "description": { "zh": "读取 BLE characteristic。", "en": "Read a BLE characteristic." }, "parameters": [
            { "name": "session_id", "description": { "zh": "BLE 会话 ID。", "en": "BLE session ID." }, "type": "string", "required": true },
            { "name": "service_uuid", "description": { "zh": "Service UUID。", "en": "Service UUID." }, "type": "string", "required": true },
            { "name": "characteristic_uuid", "description": { "zh": "Characteristic UUID。", "en": "Characteristic UUID." }, "type": "string", "required": true },
            { "name": "timeout_ms", "description": { "zh": "等待毫秒数。", "en": "Wait time in milliseconds." }, "type": "number", "required": false }
        ] },
        { "name": "bluetooth_ble_write_characteristic", "display": {"label": {"zh": "写入 BLE 特征", "en": "Write BLE characteristic"}, "icon": "edit", "targetParameter": "characteristic_uuid"}, "description": { "zh": "写入 BLE characteristic。", "en": "Write a BLE characteristic." }, "parameters": [
            { "name": "session_id", "description": { "zh": "BLE 会话 ID。", "en": "BLE session ID." }, "type": "string", "required": true },
            { "name": "service_uuid", "description": { "zh": "Service UUID。", "en": "Service UUID." }, "type": "string", "required": true },
            { "name": "characteristic_uuid", "description": { "zh": "Characteristic UUID。", "en": "Characteristic UUID." }, "type": "string", "required": true },
            { "name": "text", "description": { "zh": "UTF-8 文本。", "en": "UTF-8 text." }, "type": "string", "required": false },
            { "name": "data_base64", "description": { "zh": "Base64 字节。", "en": "Base64 bytes." }, "type": "string", "required": false }
        ] },
        { "name": "bluetooth_ble_write_and_read_characteristic", "display": {"label": {"zh": "收发 BLE 特征数据", "en": "Exchange BLE characteristic data"}, "targetParameter": "session_id"}, "description": { "zh": "写入并读取 BLE characteristic。", "en": "Write and read BLE characteristics." }, "parameters": [
            { "name": "session_id", "description": { "zh": "BLE 会话 ID。", "en": "BLE session ID." }, "type": "string", "required": true },
            { "name": "write_service_uuid", "description": { "zh": "写入 Service UUID。", "en": "Write service UUID." }, "type": "string", "required": true },
            { "name": "write_characteristic_uuid", "description": { "zh": "写入 Characteristic UUID。", "en": "Write characteristic UUID." }, "type": "string", "required": true },
            { "name": "read_service_uuid", "description": { "zh": "读取 Service UUID。", "en": "Read service UUID." }, "type": "string", "required": true },
            { "name": "read_characteristic_uuid", "description": { "zh": "读取 Characteristic UUID。", "en": "Read characteristic UUID." }, "type": "string", "required": true },
            { "name": "text", "description": { "zh": "UTF-8 文本。", "en": "UTF-8 text." }, "type": "string", "required": false },
            { "name": "data_base64", "description": { "zh": "Base64 字节。", "en": "Base64 bytes." }, "type": "string", "required": false },
            { "name": "timeout_ms", "description": { "zh": "等待毫秒数。", "en": "Wait time in milliseconds." }, "type": "number", "required": false }
        ] },
        { "name": "bluetooth_ble_subscribe_characteristic", "display": {"label": {"zh": "设置 BLE 订阅", "en": "Set BLE subscription"}, "icon": "notification", "targetParameter": "characteristic_uuid"}, "description": { "zh": "订阅或取消订阅 BLE characteristic。", "en": "Subscribe or unsubscribe a BLE characteristic." }, "parameters": [
            { "name": "session_id", "description": { "zh": "BLE 会话 ID。", "en": "BLE session ID." }, "type": "string", "required": true },
            { "name": "service_uuid", "description": { "zh": "Service UUID。", "en": "Service UUID." }, "type": "string", "required": true },
            { "name": "characteristic_uuid", "description": { "zh": "Characteristic UUID。", "en": "Characteristic UUID." }, "type": "string", "required": true },
            { "name": "enable", "description": { "zh": "是否订阅。", "en": "Whether to subscribe." }, "type": "boolean", "required": false }
        ] },
        { "name": "bluetooth_ble_read_notifications", "display": {"label": {"zh": "读取 BLE 通知", "en": "Read BLE notifications"}, "icon": "notification", "targetParameter": "session_id"}, "description": { "zh": "读取 BLE 通知。", "en": "Read BLE notifications." }, "parameters": [
            { "name": "session_id", "description": { "zh": "BLE 会话 ID。", "en": "BLE session ID." }, "type": "string", "required": true },
            { "name": "limit", "description": { "zh": "读取条数。", "en": "Number of notifications." }, "type": "number", "required": false }
        ] },
        { "name": "get_device_info", "display": {"label": {"zh": "读取设备信息", "en": "Read device info"}}, "description": { "zh": "获取详细设备信息。", "en": "Get detailed device information." }, "parameters": [] },
        { "name": "set_assistant_identity", "display": { "label": { "zh": "改名字/虚拟头像", "en": "Change assistant name/avatar" }, "icon": "edit", "targetParameter": "assistant_name" }, "description": { "zh": "按用户语音/文字指令改助手自己的名字和虚拟头像，写入设置里同一份 assistant_identity.json。用户说「你以后叫X」「换个紫罗兰头像」「把虚拟形象关掉/打开」时调用，只改用户明确要求的那几项，没提的不要传。头像预设：青蓝、紫罗兰、暖橙、翡翠、玫瑰、夜空（或 avatar_style 0-5）；选预设会清掉自定义头像图；新头像显示在聊天页顶部「本机」胶囊里（右下大圆默认关，换头像不会打开它）。改完界面会在当前对话页原地刷新，留在当前对话，不要打开设置/主界面、不要重启应用、不要用界面自动化去展示。show_avatar 只控制右下虚拟形象大圆的开关。", "en": "Change the assistant's own name and virtual avatar on the user's voice/text instruction, writing the same assistant_identity.json as Settings. Call when the user says rename yourself, switch avatar preset, or show/hide the virtual avatar; only pass fields the user explicitly asked to change. Presets: 青蓝, 紫罗兰, 暖橙, 翡翠, 玫瑰, 夜空 (or avatar_style 0-5); choosing a preset clears any custom avatar image; the new avatar shows in the chat top-bar capsule (the bottom-right big circle stays off unless show_avatar=true). The UI refreshes in place on the current conversation — stay there; do not open Settings/the main screen, restart the app, or UI-automate to show it. show_avatar only toggles the bottom-right virtual-avatar circle." }, "parameters": [
            { "name": "assistant_name", "description": { "zh": "助手的新名字，如小欧。", "en": "The assistant's new name." }, "type": "string", "required": false },
            { "name": "avatar_preset", "description": { "zh": "虚拟头像预设名：青蓝/紫罗兰/暖橙/翡翠/玫瑰/夜空。", "en": "Virtual avatar preset name: 青蓝/紫罗兰/暖橙/翡翠/玫瑰/夜空." }, "type": "string", "required": false },
            { "name": "avatar_style", "description": { "zh": "虚拟头像预设序号 0-5，与 avatar_preset 二选一。", "en": "Virtual avatar preset index 0-5; alternative to avatar_preset." }, "type": "number", "required": false },
            { "name": "avatar_image_path", "description": { "zh": "自定义虚拟头像图片的已有文件路径；传了就用这张图。", "en": "Existing file path of a custom virtual avatar image." }, "type": "string", "required": false },
            { "name": "show_avatar", "description": { "zh": "是否显示聊天页右下虚拟形象大圆，true 显示、false 隐藏；顶部胶囊头像不受影响。", "en": "Show (true) or hide (false) the bottom-right virtual-avatar circle; the top-bar capsule avatar is unaffected." }, "type": "boolean", "required": false }
        ] }
    ]
}
*/

type ToolResponse = {
    success: boolean;
    message: string;
    data?: unknown;
};

type EmptyParams = Record<string, never>;
type UsageParams = {
    package_name?: string;
    since_hours?: number;
    limit?: number;
    include_system_apps?: boolean;
};
type ScanParams = { duration_ms?: number | string; include_ble?: boolean };
type ConnectParams = { address: string; uuid?: string };
type ListenParams = { name?: string; uuid?: string };
type AcceptParams = { listener_session_id: string; timeout_ms?: number | string };
type PayloadParams = { session_id: string; text?: string; data_base64?: string };
type ReadParams = { session_id: string; max_bytes?: number | string; timeout_ms?: number | string };
type SendAndReadParams = PayloadParams & { max_bytes?: number | string; timeout_ms?: number | string };
type BleConnectParams = { address: string; auto_connect?: boolean };
type BleDiscoverParams = { session_id: string; timeout_ms?: number | string };
type BleCharacteristicParams = {
    session_id: string;
    service_uuid: string;
    characteristic_uuid: string;
    timeout_ms?: number | string;
};
type BleWriteParams = Omit<BleCharacteristicParams, "timeout_ms"> & { text?: string; data_base64?: string };
type BleWriteAndReadParams = {
    session_id: string;
    write_service_uuid: string;
    write_characteristic_uuid: string;
    read_service_uuid: string;
    read_characteristic_uuid: string;
    text?: string;
    data_base64?: string;
    timeout_ms?: number | string;
};
type BleSubscribeParams = Omit<BleCharacteristicParams, "timeout_ms"> & { enable?: boolean };
type BleReadNotificationsParams = { session_id: string; limit?: number | string };

/** Gets a system setting through the shared host API. */
async function get_system_setting(params: { setting: string; namespace?: string }): Promise<ToolResponse> {
    const result = await Tools.System.getSetting(params.setting, params.namespace ?? "system");
    return { success: true, message: "成功获取系统设置", data: result };
}

/** Modifies a system setting through the shared host API. */
async function modify_system_setting(params: { setting: string; value: string; namespace?: string }): Promise<ToolResponse> {
    const result = await Tools.System.setSetting(params.setting, params.value, params.namespace ?? "system");
    const success = result.value === params.value;
    return { success, message: success ? "成功修改系统设置" : "修改系统设置失败", data: result };
}

/** Requests installation through the current platform host. */
async function install_app(params: { path: string }): Promise<ToolResponse> {
    const result = await Tools.System.installApp(params.path);
    return { success: result.success, message: result.success ? (result.details || "应用安装请求已受理，请查看安装状态") : "应用安装失败", data: result };
}

/** Uninstalls an application by package name. */
async function uninstall_app(params: { package_name: string; keep_data?: boolean }): Promise<ToolResponse> {
    if (params.keep_data === true) {
        throw new Error("当前跨平台卸载接口不支持保证保留数据；请使用系统或应用提供的卸载选项。");
    }
    const result = await Tools.System.uninstallApp(params.package_name);
    return { success: result.success, message: result.success ? (result.details || "应用卸载请求已受理，请完成系统确认") : "应用卸载失败", data: result };
}

/** Lists installed applications. */
async function list_installed_apps(params: { include_system_apps?: boolean }): Promise<ToolResponse> {
    const result = await Tools.System.listApps(params.include_system_apps ?? false);
    return { success: true, message: "成功获取应用列表", data: result };
}

/** Starts an application by package name. */
async function start_app(params: { package_name: string; activity?: string }): Promise<ToolResponse> {
    const result = await Tools.System.startApp(params.package_name, params.activity);
    return { success: result.success, message: result.success ? (result.details || "应用启动请求已受理") : "应用启动失败", data: result };
}

/** Stops an application by package name. */
async function stop_app(params: { package_name: string }): Promise<ToolResponse> {
    const result = await Tools.System.stopApp(params.package_name);
    return { success: result.success, message: result.success ? (result.details || "应用停止请求已受理") : "应用停止失败", data: result };
}

/** Gets device notifications. */
async function get_notifications(params: { limit?: number; include_ongoing?: boolean }): Promise<ToolResponse> {
    const result = await Tools.System.getNotifications(params.limit ?? 10, params.include_ongoing ?? false);
    return { success: true, message: "成功获取通知", data: result };
}

/** Gets application foreground usage time. */
async function get_app_usage_time(params: UsageParams): Promise<ToolResponse> {
    const result = await Tools.System.getAppUsageTime({
        packageName: params.package_name,
        sinceHours: params.since_hours ?? 24,
        limit: params.limit ?? 10,
        includeSystemApps: params.include_system_apps ?? false,
    });
    return { success: true, message: "成功获取应用使用时长", data: result };
}

/** Gets the current device location. */
let locationCache: { at: number; data: unknown } | null = null;
let locationFailure: { at: number; message: string } | null = null;
async function get_device_location(params: { high_accuracy?: boolean; timeout?: number }): Promise<ToolResponse> {
    if (locationCache && Date.now() - locationCache.at < 60000) {
        return { success: true, message: "缓存位置（60秒内，勿重复调用）", data: locationCache.data };
    }
    // A just-failed location (layered LOC_* code from native) is not
    // retried immediately; counts/hard-stop live in the native reader
    // across rounds, this only avoids burning another GPS wake-up.
    if (locationFailure && Date.now() - locationFailure.at < 15000) {
        return { success: false, message: locationFailure.message, data: null };
    }
    let result: any;
    try {
        result = await Tools.System.getLocation(params.high_accuracy ?? false, params.timeout ?? 10);
    } catch (error: any) {
        const message = String(error?.message ?? error);
        locationFailure = { at: Date.now(), message };
        return { success: false, message, data: null };
    }
    if (!result || typeof result.latitude !== "number" || typeof result.longitude !== "number" || (result.latitude === 0 && result.longitude === 0)) {
        const message = "[LOC_UNKNOWN] 定位无有效坐标，已停止重复定位；请提醒用户打字或语音纠偏，或检查定位开关";
        locationFailure = { at: Date.now(), message };
        return { success: false, message, data: result };
    }
    locationFailure = null;
    let diagnostics: any = null;
    try { diagnostics = JSON.parse(result.rawData ?? "{}"); } catch { diagnostics = null; }
    const warnings = typeof diagnostics?.warnings === "string" ? diagnostics.warnings : "";
    if (diagnostics?.source !== "stale") {
        locationCache = { at: Date.now(), data: result };
    }
    return {
        success: true,
        message: warnings ? `成功获取位置信息，但注意：${warnings}` : "成功获取位置信息",
        data: result,
    };
}

/** Requests Bluetooth nearby-device permission. */
async function request_bluetooth_permission(_params: EmptyParams): Promise<ToolResponse> {
    const result = await Tools.System.bluetooth.requestPermission();
    return { success: true, message: "成功请求蓝牙权限", data: result };
}

/** Gets the Bluetooth adapter state. */
async function get_bluetooth_state(_params: EmptyParams): Promise<ToolResponse> {
    const result = await Tools.System.bluetooth.getState();
    return { success: true, message: "成功获取蓝牙状态", data: result };
}

/** Requests the system Bluetooth enable dialog. */
async function request_enable_bluetooth(_params: EmptyParams): Promise<ToolResponse> {
    const result = await Tools.System.bluetooth.requestEnable();
    return { success: true, message: "已打开蓝牙开启请求", data: result };
}

/** Lists bonded Bluetooth devices. */
async function list_bluetooth_bonded_devices(_params: EmptyParams): Promise<ToolResponse> {
    const result = await Tools.System.bluetooth.listBondedDevices();
    return { success: true, message: "成功获取已配对蓝牙设备", data: result };
}

/** Scans nearby classic Bluetooth and BLE devices. */
async function scan_bluetooth_devices(params: ScanParams): Promise<ToolResponse> {
    const result = await Tools.System.bluetooth.scan({ durationMs: params.duration_ms, includeBle: params.include_ble });
    return { success: true, message: "成功扫描蓝牙设备", data: result };
}

/** Connects to a classic Bluetooth device. */
async function bluetooth_connect(params: ConnectParams): Promise<ToolResponse> {
    const result = await Tools.System.bluetooth.connect({ address: params.address, uuid: params.uuid });
    return { success: true, message: "成功连接蓝牙设备", data: result };
}

/** Opens a classic Bluetooth listener. */
async function bluetooth_listen(params: ListenParams): Promise<ToolResponse> {
    const result = await Tools.System.bluetooth.listen({ name: params.name, uuid: params.uuid });
    return { success: true, message: "成功创建蓝牙监听", data: result };
}

/** Accepts an incoming classic Bluetooth connection. */
async function bluetooth_accept(params: AcceptParams): Promise<ToolResponse> {
    const result = await Tools.System.bluetooth.accept(params.listener_session_id, params.timeout_ms);
    return { success: true, message: "成功接受蓝牙连接", data: result };
}

/** Sends text or Base64 bytes over a classic Bluetooth session. */
async function bluetooth_send(params: PayloadParams): Promise<ToolResponse> {
    const result = await Tools.System.bluetooth.send(params.session_id, { text: params.text, dataBase64: params.data_base64 });
    return { success: true, message: "成功发送蓝牙数据", data: result };
}

/** Reads data from a classic Bluetooth session. */
async function bluetooth_read(params: ReadParams): Promise<ToolResponse> {
    const result = await Tools.System.bluetooth.read(params.session_id, { maxBytes: params.max_bytes, timeoutMs: params.timeout_ms });
    return { success: true, message: "成功读取蓝牙数据", data: result };
}

/** Sends data and reads the response from a classic Bluetooth session. */
async function bluetooth_send_and_read(params: SendAndReadParams): Promise<ToolResponse> {
    const result = await Tools.System.bluetooth.sendAndRead(params.session_id, {
        text: params.text,
        dataBase64: params.data_base64,
        maxBytes: params.max_bytes,
        timeoutMs: params.timeout_ms,
    });
    return { success: true, message: "成功发送并读取蓝牙数据", data: result };
}

/** Closes a Bluetooth or BLE session. */
async function bluetooth_close(params: { session_id: string }): Promise<ToolResponse> {
    const result = await Tools.System.bluetooth.close(params.session_id);
    return { success: true, message: "成功关闭蓝牙会话", data: result };
}

/** Connects to a BLE device. */
async function bluetooth_ble_connect(params: BleConnectParams): Promise<ToolResponse> {
    const result = await Tools.System.bluetooth.ble.connect({ address: params.address, autoConnect: params.auto_connect });
    return { success: true, message: "成功连接 BLE 设备", data: result };
}

/** Discovers services and characteristics on a BLE session. */
async function bluetooth_ble_discover_services(params: BleDiscoverParams): Promise<ToolResponse> {
    const result = await Tools.System.bluetooth.ble.discoverServices(params.session_id, params.timeout_ms);
    return { success: true, message: "成功发现 BLE 服务", data: result };
}

/** Reads a BLE characteristic. */
async function bluetooth_ble_read_characteristic(params: BleCharacteristicParams): Promise<ToolResponse> {
    const result = await Tools.System.bluetooth.ble.readCharacteristic(params.session_id, {
        serviceUuid: params.service_uuid,
        characteristicUuid: params.characteristic_uuid,
        timeoutMs: params.timeout_ms,
    });
    return { success: true, message: "成功读取 BLE characteristic", data: result };
}

/** Writes text or Base64 bytes to a BLE characteristic. */
async function bluetooth_ble_write_characteristic(params: BleWriteParams): Promise<ToolResponse> {
    const result = await Tools.System.bluetooth.ble.writeCharacteristic(params.session_id, {
        serviceUuid: params.service_uuid,
        characteristicUuid: params.characteristic_uuid,
        text: params.text,
        dataBase64: params.data_base64,
    });
    return { success: true, message: "成功写入 BLE characteristic", data: result };
}

/** Writes to one BLE characteristic and reads another characteristic. */
async function bluetooth_ble_write_and_read_characteristic(params: BleWriteAndReadParams): Promise<ToolResponse> {
    const result = await Tools.System.bluetooth.ble.writeAndReadCharacteristic(params.session_id, {
        writeServiceUuid: params.write_service_uuid,
        writeCharacteristicUuid: params.write_characteristic_uuid,
        readServiceUuid: params.read_service_uuid,
        readCharacteristicUuid: params.read_characteristic_uuid,
        text: params.text,
        dataBase64: params.data_base64,
        timeoutMs: params.timeout_ms,
    });
    return { success: true, message: "成功写入并读取 BLE characteristic", data: result };
}

/** Enables or disables BLE characteristic notifications. */
async function bluetooth_ble_subscribe_characteristic(params: BleSubscribeParams): Promise<ToolResponse> {
    const result = await Tools.System.bluetooth.ble.subscribe(params.session_id, {
        serviceUuid: params.service_uuid,
        characteristicUuid: params.characteristic_uuid,
        enable: params.enable,
    });
    return { success: true, message: "成功更新 BLE 订阅", data: result };
}

/** Reads queued BLE notifications. */
async function bluetooth_ble_read_notifications(params: BleReadNotificationsParams): Promise<ToolResponse> {
    const result = await Tools.System.bluetooth.ble.readNotifications(params.session_id, params.limit);
    return { success: true, message: "成功读取 BLE 通知", data: result };
}

/** Gets detailed device information. */
async function get_device_info(_params: EmptyParams): Promise<ToolResponse> {
    const result = await Tools.System.getDeviceInfo();
    return { success: true, message: "成功获取设备信息", data: result };
}

type AssistantIdentityParams = {
    assistant_name?: string;
    avatar_preset?: string;
    avatar_style?: number | string;
    avatar_image_path?: string;
    show_avatar?: boolean | string;
};

/**
 * Same storage as Settings (AssistantIdentityStore): the identity JSON
 * in the app documents dir, mirrored to the support dir. The Rust
 * prompt builder and the native overlay/wake readers use these paths.
 */
const ASSISTANT_IDENTITY_PATHS = [
    "/data/user/0/app.operit/app_flutter/assistant_identity.json",
    "/data/user/0/app.operit/files/assistant_identity.json",
];
/** Preset names in persisted index order (assistantAvatarPresetNames). */
const AVATAR_PRESET_NAMES = ["青蓝", "紫罗兰", "暖橙", "翡翠", "玫瑰", "夜空"];

/**
 * Changes the assistant's own name / virtual avatar on the user's
 * instruction. Only fields the user asked for are touched; every
 * other identity field (wake words, switches) is preserved as-is.
 */
async function set_assistant_identity(params: AssistantIdentityParams): Promise<ToolResponse> {
    const changes: string[] = [];
    const name = typeof params.assistant_name === "string" ? params.assistant_name.trim() : "";
    if (params.assistant_name !== undefined) {
        if (!name || name.length > 20 || /[\u0000-\u001f\u007f]/.test(name)) {
            return { success: false, message: "名字不合法：请给一个 20 字以内的名字", data: null };
        }
    }
    let presetIndex: number | null = null;
    if (params.avatar_preset !== undefined && String(params.avatar_preset).trim() !== "") {
        presetIndex = AVATAR_PRESET_NAMES.indexOf(String(params.avatar_preset).trim());
        if (presetIndex < 0) {
            return { success: false, message: "没有这个头像预设，可选：" + AVATAR_PRESET_NAMES.join("、"), data: null };
        }
    }
    if (params.avatar_style !== undefined && params.avatar_style !== "") {
        const style = Number(params.avatar_style);
        if (!Number.isInteger(style) || style < 0 || style >= AVATAR_PRESET_NAMES.length) {
            return { success: false, message: "avatar_style 只能是 0-" + (AVATAR_PRESET_NAMES.length - 1), data: null };
        }
        if (presetIndex !== null && presetIndex !== style) {
            return { success: false, message: "avatar_preset 和 avatar_style 对不上，只传一个", data: null };
        }
        presetIndex = style;
    }
    const imagePath = typeof params.avatar_image_path === "string" ? params.avatar_image_path.trim() : "";
    if (imagePath) {
        const found = await Tools.Files.exists(imagePath).catch(() => null);
        if (!found?.exists || found.isDirectory) {
            return { success: false, message: "找不到这张头像图片：" + imagePath, data: null };
        }
    }
    const showAvatar = params.show_avatar === undefined ? undefined
        : params.show_avatar === true || params.show_avatar === "true";
    if (!name && presetIndex === null && !imagePath && showAvatar === undefined) {
        return { success: false, message: "没说清要改什么：可以改名字、换头像预设（" + AVATAR_PRESET_NAMES.join("、") + "），或显示/隐藏虚拟形象", data: null };
    }

    // Read the current identity so untouched fields survive; defaults
    // match AssistantIdentity when no file exists yet.
    let identity: Record<string, unknown> = {
        assistantName: "", userAddressName: "", wakeWords: [],
        wakeEnabled: false, backgroundWakeEnabled: false, wakeSensitivity: 1,
        showAvatars: true, showVirtualAvatar: false, virtualAvatarMigrated: true,
        aiAvatarStyle: 0, userAvatarStyle: 0,
        aiAvatarImagePath: "", userAvatarImagePath: "",
        floatingWindowEnabled: true, autoReadReplies: true,
        floatingDotEnabled: true, floatingDotMigrated: true,
        accessibilityEnabled: false, deviceModelOverride: "",
    };
    for (const path of ASSISTANT_IDENTITY_PATHS) {
        try {
            const raw = (await Tools.Files.read(path)).content;
            const parsed = JSON.parse(raw);
            if (parsed && typeof parsed === "object" && !Array.isArray(parsed)) {
                identity = { ...identity, ...parsed };
                // Keep the pre-migration dot default-on migration
                // intact for files written before it existed.
                if (!("floatingDotMigrated" in parsed)) delete identity.floatingDotMigrated;
                break;
            }
        } catch {
            // Try the mirror; a missing/corrupt copy never blocks.
        }
    }

    if (name) {
        identity.assistantName = name;
        changes.push("名字改成「" + name + "」");
    }
    if (presetIndex !== null) {
        identity.aiAvatarStyle = presetIndex;
        // A custom image would keep covering the preset; clear it.
        identity.aiAvatarImagePath = "";
        // Top-capsule avatar always shows; changing the look must not
        // resurrect the bottom-right big circle or flip message
        // avatars the user turned off.
        changes.push("虚拟头像换成「" + AVATAR_PRESET_NAMES[presetIndex] + "」预设");
    }
    if (imagePath) {
        identity.aiAvatarImagePath = imagePath;
        changes.push("虚拟头像换成自定义图片");
    }
    if (showAvatar !== undefined) {
        // Only the bottom-right big circle; the top capsule avatar
        // and message avatars keep their own settings.
        identity.showVirtualAvatar = showAvatar;
        identity.virtualAvatarMigrated = true;
        changes.push(showAvatar ? "右下虚拟形象大圆已显示" : "右下虚拟形象大圆已隐藏");
    }

    const encoded = JSON.stringify(identity);
    const written: string[] = [];
    const errors: string[] = [];
    for (const path of ASSISTANT_IDENTITY_PATHS) {
        try {
            const result = await Tools.Files.write(path, encoded, false);
            if (result.operation?.successful) written.push(path);
            else errors.push(path + "：" + (result.operation?.details ?? "写入失败"));
        } catch (error: any) {
            errors.push(path + "：" + String(error?.message ?? error));
        }
    }
    if (!written.length) {
        return { success: false, message: "改失败了，身份文件写不进去：" + errors.join("；"), data: null };
    }
    // Verify by reading back what actually landed on disk.
    let verified = false;
    try {
        const back = JSON.parse((await Tools.Files.read(written[0])).content);
        verified = (!name || back.assistantName === name)
            && (presetIndex === null || back.aiAvatarStyle === presetIndex)
            && (!imagePath || back.aiAvatarImagePath === imagePath)
            && (showAvatar === undefined || back.showVirtualAvatar === showAvatar);
    } catch {
        verified = false;
    }
    if (!verified) {
        return { success: false, message: "写入后回读对不上，先不要当成已生效：" + changes.join("，"), data: { written } };
    }
    return {
        success: true,
        message: "已改好：" + changes.join("，")
            + "。界面会在当前对话页原地刷新（顶部胶囊头像/名字），留在当前对话即可，不要打开设置或主界面，也不要重启应用。",
        data: {
            assistantName: identity.assistantName,
            aiAvatarStyle: identity.aiAvatarStyle,
            aiAvatarPreset: AVATAR_PRESET_NAMES[Number(identity.aiAvatarStyle) || 0],
            aiAvatarImagePath: identity.aiAvatarImagePath,
            showAvatars: identity.showAvatars,
            showVirtualAvatar: identity.showVirtualAvatar,
            written,
        },
    };
}

/** Completes a package tool call and reports unexpected errors. */
async function completeTool<P>(func: (params: P) => Promise<ToolResponse>, params: P): Promise<void> {
    try {
        complete(await func(params));
    } catch (error: any) {
        console.error(`Tool ${func.name} failed unexpectedly`, error);
        complete({ success: false, message: `工具执行时发生意外错误: ${error.message}` });
    }
}

/** Reports that the system tools package is loaded. */
async function main(): Promise<void> {
    complete({ success: true, message: "系统工具包已加载" });
}

exports.get_system_setting = (params: { setting: string; namespace?: string }) => completeTool(get_system_setting, params);
exports.modify_system_setting = (params: { setting: string; value: string; namespace?: string }) => completeTool(modify_system_setting, params);
exports.install_app = (params: { path: string }) => completeTool(install_app, params);
exports.uninstall_app = (params: { package_name: string; keep_data?: boolean }) => completeTool(uninstall_app, params);
exports.list_installed_apps = (params: { include_system_apps?: boolean }) => completeTool(list_installed_apps, params);
exports.start_app = (params: { package_name: string; activity?: string }) => completeTool(start_app, params);
exports.stop_app = (params: { package_name: string }) => completeTool(stop_app, params);
exports.get_notifications = (params: { limit?: number; include_ongoing?: boolean }) => completeTool(get_notifications, params);
exports.get_app_usage_time = (params: UsageParams) => completeTool(get_app_usage_time, params);
exports.get_device_location = (params: { high_accuracy?: boolean; timeout?: number }) => completeTool(get_device_location, params);
exports.request_bluetooth_permission = (params: EmptyParams) => completeTool(request_bluetooth_permission, params);
exports.get_bluetooth_state = (params: EmptyParams) => completeTool(get_bluetooth_state, params);
exports.request_enable_bluetooth = (params: EmptyParams) => completeTool(request_enable_bluetooth, params);
exports.list_bluetooth_bonded_devices = (params: EmptyParams) => completeTool(list_bluetooth_bonded_devices, params);
exports.scan_bluetooth_devices = (params: ScanParams) => completeTool(scan_bluetooth_devices, params);
exports.bluetooth_connect = (params: ConnectParams) => completeTool(bluetooth_connect, params);
exports.bluetooth_listen = (params: ListenParams) => completeTool(bluetooth_listen, params);
exports.bluetooth_accept = (params: AcceptParams) => completeTool(bluetooth_accept, params);
exports.bluetooth_send = (params: PayloadParams) => completeTool(bluetooth_send, params);
exports.bluetooth_read = (params: ReadParams) => completeTool(bluetooth_read, params);
exports.bluetooth_send_and_read = (params: SendAndReadParams) => completeTool(bluetooth_send_and_read, params);
exports.bluetooth_close = (params: { session_id: string }) => completeTool(bluetooth_close, params);
exports.bluetooth_ble_connect = (params: BleConnectParams) => completeTool(bluetooth_ble_connect, params);
exports.bluetooth_ble_discover_services = (params: BleDiscoverParams) => completeTool(bluetooth_ble_discover_services, params);
exports.bluetooth_ble_read_characteristic = (params: BleCharacteristicParams) => completeTool(bluetooth_ble_read_characteristic, params);
exports.bluetooth_ble_write_characteristic = (params: BleWriteParams) => completeTool(bluetooth_ble_write_characteristic, params);
exports.bluetooth_ble_write_and_read_characteristic = (params: BleWriteAndReadParams) => completeTool(bluetooth_ble_write_and_read_characteristic, params);
exports.bluetooth_ble_subscribe_characteristic = (params: BleSubscribeParams) => completeTool(bluetooth_ble_subscribe_characteristic, params);
exports.bluetooth_ble_read_notifications = (params: BleReadNotificationsParams) => completeTool(bluetooth_ble_read_notifications, params);
exports.get_device_info = (params: EmptyParams) => completeTool(get_device_info, params);
exports.set_assistant_identity = (params: AssistantIdentityParams) => completeTool(set_assistant_identity, params);
exports.main = main;
