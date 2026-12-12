package app.operit

import android.Manifest
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.Binder
import android.os.Build
import android.os.DeadObjectException
import android.os.ParcelFileDescriptor
import android.os.Process
import android.os.RemoteException
import android.util.Base64
import app.operit.core.tools.system.AndroidPrivilegedCommandExecutor
import app.operit.core.tools.system.AndroidPrivilegedCommandTarget
import app.operit.windowserver.IUiServer
import java.io.File
import java.util.UUID
import java.util.concurrent.CompletableFuture
import java.util.concurrent.TimeUnit
import org.json.JSONArray
import org.json.JSONObject

/** Deploys the uninstalled Android window payload through the existing privileged command Host. */
internal class AndroidUiServer(private val context: Context) {
    private val owner = Binder()
    @Volatile private var server: IUiServer? = null
    @Volatile private var released = false

    // Anti-repeat state: same app opens once, same failing step stops
    // after two failures, and one operation burst has a step cap.
    private var lastLaunchComponent: String? = null
    private var lastLaunchAtMs = 0L
    private var lastLaunchResult: JSONObject? = null
    // Per-signature failure counts: one step failing twice blocks only
    // that step, other steps (and read-only reads) stay usable.
    private val failCounts = mutableMapOf<String, Int>()
    // Sensitive-action confirmation state machine: the first sensitive
    // tap is always blocked and registers a pending confirmation bound
    // to signature+target+package; only an identical retry within
    // 10 minutes (after asking the user) is allowed, exactly once.
    private var pendingConfirmSignature: String? = null
    private var pendingConfirmTarget: String? = null
    private var pendingConfirmPackage: String? = null
    private var pendingConfirmExpiresAtMs = 0L
    // Last verification conclusion, injected once as a synthetic node
    // into the next get_page_info so it survives context compaction.
    private var lastVerificationConclusion: String? = null
    private var lastVerificationAtMs = 0L
    private var lastCheckpointInjectedTs = 0L
    private var stepWindowStartMs = 0L
    private var stepCount = 0
    private var distinctSuccess = mutableSetOf<String>()
    private var lastSuccessAtMs = 0L
    private var lastOverlayUpdateMs = 0L
    // Dead-loop detection (Open-AutoGLM community idea, Apache-2.0):
    // same action signature + unchanged screen hash, 3rd time blocked.
    private var repeatSignature: String? = null
    private var repeatScreenHash = 0
    private var repeatCount = 0
    // Verification cap: consecutive get_page_info reads of an unchanged
    // screen with no input in between. After 3, the reply carries a hard
    // stop-and-report instruction instead of letting the model re-read
    // forever; any input operation resets the counter.
    private var verifyReadHash = 0
    private var verifyReadCount = 0

    /** Selects the already-authorized platform capability without requesting permissions. */
    fun isAuthorized(): Boolean = Build.VERSION.SDK_INT >= 30 && (liveServer() != null ||
        AndroidPrivilegeAuthorization.isShizukuAuthorized() || AndroidPrivilegeAuthorization.hasRootConsent(context))

    /** Returns the cached server only while its Binder is alive; a dead
     * endpoint (e.g. killed after an overlay install) is dropped so the
     * next call redeploys a fresh server instead of failing forever. */
    @Synchronized
    private fun liveServer(): IUiServer? {
        val endpoint = server ?: return null
        if (endpoint.asBinder().isBinderAlive) return endpoint
        android.util.Log.w("OperitUiServer", "Android UI server died; will redeploy on next use")
        server = null
        return null
    }

    /** Launches an ordinary application in the Host's independently rendered native window. */
    @Synchronized
    fun launch(component: String): JSONObject {
        checkAutomationNotHalted()
        enforceAppAccess(component.substringBefore('/'))
        check(android.provider.Settings.canDrawOverlays(context)) { "Enable the existing Android overlay permission for native windows" }
        // Anti-repeat: the same app opens once. A repeat launch of the
        // same component within 15s returns the first result instead of
        // spawning another window/task in the background.
        val now = System.currentTimeMillis()
        val cached = lastLaunchResult
        if (component == lastLaunchComponent && cached != null &&
            now - lastLaunchAtMs < 15_000
        ) {
            android.util.Log.w(
                "OperitUiServer",
                "Anti-repeat: duplicate launch of $component ignored",
            )
            OperationOverlayService.show(context, "已打开，正在操作…")
            return JSONObject(cached.toString())
        }
        val result = call(
            requireServer(),
            JSONObject().put("operation", "launch").put("component", component),
        )
        result.put(
            "taskGuidance",
            "目标应用已打开。若用户目标只是打开/查看该应用，目标已达成：" +
                "立即调用 complete_ui_operation 结束并回复用户，不要再截图、读屏或重复确认。" +
                "只有目标还没达成时才继续下一步操作。",
        )
        lastLaunchComponent = component
        lastLaunchAtMs = now
        lastLaunchResult = result
        OperationOverlayService.show(
            context,
            "正在操作 ${component.substringBefore('/').substringAfterLast('.')}…",
        )
        return result
    }


    /**
     * Hard app-access block (Settings 应用接入): reads app_access.json
     * from the app sandbox and refuses to launch/operate packages the
     * user switched off, or any non-selected package when
     * restrictToSelected is on. Own package always allowed; unreadable
     * config keeps previous behavior (prompt-level rule still applies).
     */
    private fun enforceAppAccess(packageName: String?) {
        val pkg = packageName?.trim().orEmpty()
        if (pkg.isEmpty() || pkg == context.packageName) return
        val candidates = listOf(
            java.io.File(context.filesDir, "app_access.json"),
            java.io.File(context.filesDir, "app_flutter/app_access.json"),
        )
        for (file in candidates) {
            try {
                if (!file.exists()) continue
                val json = JSONObject(file.readText())
                fun packages(key: String): Set<String> {
                    val array = json.optJSONArray(key) ?: return emptySet()
                    return (0 until array.length()).mapNotNull { index ->
                        array.optJSONObject(index)?.optString("packageName")
                            ?.takeIf { it.isNotEmpty() }
                    }.toSet()
                }
                val allowed = if (json.optBoolean("restrictToSelected", false)) {
                    pkg in packages("allowedApps")
                } else {
                    pkg !in packages("deniedApps")
                }
                check(allowed) {
                    "应用接入已拦截：$pkg 未被允许操作，请在设置的应用接入里打开"
                }
                return
            } catch (error: IllegalStateException) {
                throw error
            } catch (_: Exception) {
                // Try next candidate / fall back to prompt-level rule.
            }
        }
    }

    /** Finds package references anywhere in an automation request. */
    private fun enforceAppAccessInRequest(node: Any?) {
        when (node) {
            is JSONObject -> {
                val keys = node.keys()
                while (keys.hasNext()) {
                    val key = keys.next()
                    val value = node.opt(key)
                    if (value is String && key in setOf("packageName", "package", "targetPackage")) {
                        enforceAppAccess(value)
                    } else if (value is String && key == "component") {
                        enforceAppAccess(value.substringBefore('/'))
                    } else {
                        enforceAppAccessInRequest(value)
                    }
                }
            }
            is JSONArray -> for (index in 0 until node.length()) {
                enforceAppAccessInRequest(node.opt(index))
            }
        }
    }

    /** Streams full native UI responses without requiring an installed accessibility service. */
    fun executeAutomation(request: JSONObject): JSONObject {
        if (request.optString("operation") !in HALT_EXEMPT_OPERATIONS) {
            checkAutomationNotHalted()
        }
        enforceAppAccessInRequest(request)
        // Anti-loop guard (progress-aware): identical step failing twice
        // stops the third attempt; the burst budget grows while distinct
        // steps keep succeeding (slow-but-progressing tasks are not cut
        // off), and only no-progress spinning hits the cap.
        val operation = request.optString("operation")
        val isInput = operation in INPUT_OPERATIONS
        val isReadOnly = operation in READ_ONLY_OPERATIONS
        val signature = normalizedSignature(request)
        // Cross-operation target key: tap/click_element/long_press on the
        // same element (or same rounded point) share one failure count,
        // so switching operations cannot bypass the anti-loop limit.
        val targetKey = targetSignature(request, signature)
        // Read-only reads never consume the step budget and are never
        // fail-blocked: the model must always be able to look again.
        val step = synchronized(this) {
            val now = System.currentTimeMillis()
            if (now - stepWindowStartMs > 900_000) {
                stepWindowStartMs = now
                stepCount = 0
                distinctSuccess.clear()
                failCounts.clear()
            }
            if (isReadOnly) {
                stepCount
            } else {
                if ((failCounts[targetKey] ?: 0) >= 2) {
                    OperationOverlayService.show(context,
                        "这一步已失败2次，已停止。请打字或语音纠偏，或告诉我换什么方法。")
                }
                check((failCounts[targetKey] ?: 0) < 2) {
                    "防打转：同一步已失败2次，已停止这一步。请向用户汇报卡在哪一步和失败原因，不要再重试同一步；换方法或先读界面确认状态。"
                }
                stepCount += 1
                // Base 80, +40 per 20 distinct successful steps, max 240.
                val budget = minOf(240, 80 + (distinctSuccess.size / 20) * 40)
                if (stepCount > budget) {
                    OperationOverlayService.show(context,
                        "操作步数已达上限且无新进展，已停止。请打字或语音纠偏。")
                }
                check(stepCount <= budget) {
                    "防打转：长时间没有新进展（已操作${stepCount}步），已停止。请向用户汇报进度和卡点，等用户确认再继续。"
                }
                stepCount
            }
        }
        // Snapshot before input for dead-loop/danger checks and the
        // after-action verification summary. Best-effort: a failed
        // snapshot never blocks the action itself.
        val beforePage = if (isInput) {
            try {
                executeAutomationRaw(
                    JSONObject().put("operation", "get_page_info")
                        .put("parameters", snapshotParameters(request)),
                )
            } catch (_: Exception) { null }
        } else null
        if (isInput && beforePage != null) {
            // Sensitive/confirm blocks throw before the try below, so
            // they never count as step failures, but they ARE audited:
            // blocked events are exactly what the operation log is for.
            try {
                checkSensitiveAction(request, beforePage, signature)
            } catch (blocked: Exception) {
                appendOperationLog(request, beforePage, false, "BLOCKED: " + (blocked.message ?: ""))
                throw blocked
            }
            val hash = screenHash(beforePage)
            synchronized(this) {
                if (targetKey == repeatSignature && hash == repeatScreenHash) {
                    repeatCount += 1
                } else {
                    repeatSignature = targetKey
                    repeatScreenHash = hash
                    repeatCount = 1
                }
                if (repeatCount >= 3) {
                    val msg = "防打转：同一目标已连续操作且界面无变化（换操作方式也计数），已硬拦截。请换一种方法，或停下向用户汇报卡点，不要再重复同一目标。"
                    OperationOverlayService.show(context,
                        "同一目标操作无变化，已停止。请打字或语音纠偏。")
                    appendOperationLog(request, beforePage, false, "BLOCKED: $msg")
                    error(msg)
                }
            }
        }
        try {
            if (operation !in HALT_EXEMPT_OPERATIONS) checkAutomationNotHalted()
            if (operation == "capture_screenshot") {
                // Screenshots are verification reads too: they share the
                // unchanged-screen cap so the model cannot bypass it by
                // alternating get_page_info and capture_screenshot.
                val reads = synchronized(this) { verifyReadCount += 1; verifyReadCount }
                if (reads > 3) {
                    OperationOverlayService.show(context,
                        "已多次确认界面，已停止重复截图/读屏。")
                    error("防打转：已连续截图/读屏确认${reads}次且无新操作。目标达成或验证通过就立即 complete_ui_operation 并回复用户，不要再截图/读屏重复确认；未达成则汇报卡点等用户决定。")
                }
            }
            val response = executeAutomationRaw(request)
            if (operation == "get_page_info") {
                injectAutomationHints(response)
                addTextSummary(response)
                val hash = screenHash(response)
                val reads = synchronized(this) {
                    if (hash == verifyReadHash) verifyReadCount += 1
                    else { verifyReadHash = hash; verifyReadCount = 1 }
                    verifyReadCount
                }
                if (reads > 3) {
                    OperationOverlayService.show(context,
                        "界面无变化，已停止重复读取。请打字或语音纠偏。")
                    error("防打转：同一界面已连续读取${reads}次且无变化，已硬停止。请在浮层提醒用户可打字或语音纠偏，并汇报卡点，不要再读屏重试。")
                }
                if (reads >= 3) {
                    response.put(
                        "verificationCap",
                        "验证已达上限：同一界面已连续读取${reads}次且无变化。不要再读屏重试；" +
                            "结果已确认就汇报结果，未确认就浮层汇报失败原因和卡点，等用户决定。",
                    )
                }
                if (pageTexts(response).size < 3) {
                    response.put(
                        "treeEmptyHint",
                        "控件树几乎为空（该页面可能不暴露节点）：改用 capture_screenshot 截图识别文字与坐标再操作，" +
                            "不要凭空点击；截图也读不到就如实汇报，不要瞎操作。",
                    )
                }
            }
            if (isInput) synchronized(this) { verifyReadCount = 0; verifyReadHash = 0 }
            if (isInput) {
                addVerification(response, beforePage, request)
                writeCheckpoint(request, signature, beforePage, response)
            }
            if (!isReadOnly) appendOperationLog(request, beforePage, true, null)
            if (operation == "capture_screenshot" &&
                synchronized(this) { verifyReadCount } >= 3
            ) {
                response.put(
                    "verificationCap",
                    "验证已达上限：不要再截图/读屏确认。目标达成立即 complete_ui_operation 并回复；未达成汇报卡点。",
                )
            }
            if (operation in COMPLETE_OPERATIONS) clearCheckpoint()
            if (operation == "complete_ui_operation") {
                haltAutomation("completed")
                response.put(
                    "taskEnded",
                    "本次界面操作已结束。禁止再调用任何界面工具（包括截图/读屏），立即回复用户汇报结果。",
                )
            }
            synchronized(this) {
                failCounts.remove(targetKey)
                if (!isReadOnly) distinctSuccess.add(signature)
                lastSuccessAtMs = System.currentTimeMillis()
                val now = System.currentTimeMillis()
                if (!isReadOnly && now - lastOverlayUpdateMs > 2_000) {
                    lastOverlayUpdateMs = now
                    OperationOverlayService.show(context, "正在操作…第${step}步")
                }
            }
            return response
        } catch (error: Exception) {
            if (!isReadOnly) appendOperationLog(request, beforePage, false, error.message)
            if (!isReadOnly) synchronized(this) {
                failCounts[targetKey] = (failCounts[targetKey] ?: 0) + 1
            }
            throw error
        }
    }

    /**
     * Append-only audit log of UI automation actions so the user can
     * review what was tapped/typed. Input text is redacted to length.
     * Stored in app_flutter/operation_log.jsonl (Dart documents dir),
     * capped at the most recent 500 entries. Best-effort.
     */
    private fun appendOperationLog(
        request: JSONObject,
        beforePage: JSONObject?,
        success: Boolean,
        error: String?,
    ) {
        try {
            val dir = java.io.File(context.filesDir, "app_flutter")
            dir.mkdirs()
            val file = java.io.File(dir, "operation_log.jsonl")
            val params = JSONObject()
            val source = request.optJSONObject("parameters")
            if (source != null) {
                val keys = source.keys()
                while (keys.hasNext()) {
                    val key = keys.next()
                    val value = source.opt(key)
                    if (key == "text" || key == "input_text") {
                        params.put(key, "[${value?.toString()?.length ?: 0}字]")
                    } else {
                        params.put(key, value?.toString()?.take(120))
                    }
                }
            }
            val entry = JSONObject()
                .put("ts", System.currentTimeMillis())
                .put("operation", request.optString("operation"))
                .put("packageName", beforePage?.optString("packageName") ?: "")
                .put("parameters", params)
                .put("success", success)
                .put("error", error ?: "")
            file.appendText(entry.toString() + "\n")
            val lines = file.readLines()
            if (lines.size > 500) {
                file.writeText(lines.takeLast(500).joinToString("\n") + "\n")
            }
        } catch (_: Exception) {
            // Logging must never break the action itself.
        }
    }

    /** Visible texts of a page snapshot, de-duplicated (order kept). */
    private fun pageTexts(page: JSONObject): List<String> {
        val texts = LinkedHashSet<String>()
        fun walk(node: JSONObject?) {
            if (node == null || texts.size >= 400) return
            val text = node.optString("text").trim()
            val desc = node.optString("contentDesc").trim()
            if (text.isNotEmpty()) texts.add(text)
            if (desc.isNotEmpty() && desc != text) texts.add(desc)
            val children = node.optJSONArray("children") ?: return
            for (index in 0 until children.length()) walk(children.optJSONObject(index))
        }
        walk(page.optJSONObject("uiElements"))
        return texts.toList()
    }

    /** Cheap screen fingerprint: package + visible-text hash. */
    private fun screenHash(page: JSONObject): Int =
        (page.optString("packageName") + "|" + pageTexts(page).joinToString("|")).hashCode()

    /**
     * Node de-noise subset: merged de-duplicated texts sorted top to
     * bottom (by bounds when parseable), capped, added alongside the
     * full tree so weak free models get a readable summary first.
     */
    private fun addTextSummary(page: JSONObject) {
        try {
            val rows = mutableListOf<Pair<Int, String>>()
            val seen = HashSet<String>()
            fun walk(node: JSONObject?) {
                if (node == null || rows.size >= 200) return
                val text = node.optString("text").trim()
                    .ifEmpty { node.optString("contentDesc").trim() }
                if (text.isNotEmpty() && seen.add(text)) {
                    val numbers = Regex("-?\\d+").findAll(node.optString("bounds"))
                        .map { it.value.toIntOrNull() ?: 0 }.toList()
                    rows.add((if (numbers.size >= 2) numbers[1] else Int.MAX_VALUE) to text)
                }
                val children = node.optJSONArray("children") ?: return
                for (index in 0 until children.length()) walk(children.optJSONObject(index))
            }
            walk(page.optJSONObject("uiElements"))
            val summary = JSONArray()
            rows.sortedBy { it.first }.take(120).forEach { summary.put(it.second) }
            page.put("textSummary", summary)
        } catch (_: Exception) {
            // Summary is a bonus; the full tree is already in the reply.
        }
    }


    /**
     * Normalized step signature: parameter order, whitespace, case of
     * labels and small coordinate jitter (rounded to 10px) do not make
     * a repeated step look new; user_confirmed and other volatile keys
     * are ignored so a confirmed retry matches the blocked attempt.
     */
    private fun normalizedSignature(request: JSONObject): String {
        val parameters = request.optJSONObject("parameters")
        val canonical = StringBuilder(request.optString("operation"))
        if (parameters != null) {
            val keys = mutableListOf<String>()
            val iterator = parameters.keys()
            while (iterator.hasNext()) keys.add(iterator.next())
            for (key in keys.sorted()) {
                if (key in VOLATILE_PARAMETER_KEYS) continue
                val value = parameters.opt(key)
                canonical.append('|').append(key).append('=')
                when (value) {
                    is Number -> if (key in COORDINATE_KEYS) {
                        canonical.append(Math.round(value.toDouble() / 10.0) * 10)
                    } else {
                        canonical.append(value.toDouble().toLong())
                    }
                    is String -> canonical.append(
                        value.trim().replace(Regex("\\s+"), " ").lowercase(),
                    )
                    else -> canonical.append(value?.toString() ?: "null")
                }
            }
        }
        return request.optString("operation") + ":" + canonical.toString().hashCode()
    }

    /**
     * Target identity ignoring the operation verb: element text/desc/id,
     * else rounded coordinates, else app package, else the full signature.
     */
    private fun targetSignature(request: JSONObject, signature: String): String {
        val parameters = request.optJSONObject("parameters") ?: return signature
        for (key in listOf("text", "contentDesc", "resourceId", "label")) {
            val value = parameters.optString(key).trim().lowercase()
            if (value.isNotEmpty() && request.optString("operation") in INPUT_OPERATIONS) {
                return "ui:$value"
            }
        }
        if (parameters.has("x") && parameters.has("y")) {
            val x = Math.round(parameters.optDouble("x") / 10.0) * 10
            val y = Math.round(parameters.optDouble("y") / 10.0) * 10
            return "ui:@$x,$y"
        }
        for (key in listOf("packageName", "package", "targetPackage", "component")) {
            val value = parameters.optString(key).trim().lowercase()
            if (value.isNotEmpty()) return "app:${value.substringBefore('/')}"
        }
        return signature
    }

    /** Snapshot reads must target the same window/display as the input. */
    private fun snapshotParameters(request: JSONObject): JSONObject {
        val source = request.optJSONObject("parameters") ?: return JSONObject()
        val copy = JSONObject()
        for (key in listOf("display_id", "window_id")) {
            if (source.has(key) && !source.isNull(key)) copy.put(key, source.opt(key))
        }
        return copy
    }

    private fun checkpointFile(): java.io.File =
        java.io.File(context.filesDir, "automation_checkpoint.json")

    /**
     * Checkpoint after every input op (sanitized: never the typed
     * text), so a later get_page_info can remind the model where it
     * left off even after context loss. Cleared on complete/close.
     */
    private fun writeCheckpoint(
        request: JSONObject,
        signature: String,
        beforePage: JSONObject?,
        response: JSONObject,
    ) {
        try {
            val parameters = request.optJSONObject("parameters") ?: JSONObject()
            val safe = JSONObject()
            val iterator = parameters.keys()
            while (iterator.hasNext()) {
                val key = iterator.next()
                if (key in setOf("text", "user_confirmed", "password")) continue
                val value = parameters.opt(key)
                if (value is String || value is Number || value is Boolean) {
                    safe.put(key, value)
                }
            }
            val checkpoint = JSONObject()
                .put("ts", System.currentTimeMillis())
                .put("operation", request.optString("operation"))
                .put("signature", signature)
                .put("packageName", response.optString("packageName")
                    .ifEmpty { beforePage?.optString("packageName") ?: "" })
                .put("parameters", safe)
                .put("verification", response.optString("verification"))
                .put("pageChanged", response.optBoolean("pageChanged", false))
            checkpointFile().writeText(checkpoint.toString())
        } catch (_: Exception) {
            // Checkpoint is a resume hint; never fail the action for it.
        }
    }

    private fun clearCheckpoint() {
        try { checkpointFile().delete() } catch (_: Exception) { }
        synchronized(this) { lastCheckpointInjectedTs = 0L }
    }

    /**
     * Injects the last verification conclusion (once) and the latest
     * checkpoint (once per checkpoint) as synthetic hint nodes at the
     * top of the tree, plus a top-level automationHints array, so the
     * next get_page_info carries them into the model context.
     */
    private fun injectAutomationHints(page: JSONObject) {
        try {
            val hints = mutableListOf<Pair<String, String>>()
            synchronized(this) {
                val conclusion = lastVerificationConclusion
                if (!conclusion.isNullOrEmpty() &&
                    System.currentTimeMillis() - lastVerificationAtMs < 1_800_000
                ) {
                    hints.add(
                        "operit.synthetic.verification" to
                            "[Operit验证] 上一步结论：$conclusion",
                    )
                }
                lastVerificationConclusion = null
            }
            val file = checkpointFile()
            if (file.exists()) {
                val checkpoint = JSONObject(file.readText())
                val ts = checkpoint.optLong("ts", 0L)
                val ageMs = System.currentTimeMillis() - ts
                if (ts <= 0L || ageMs > 7_200_000) {
                    file.delete()
                } else if (ts != synchronized(this) { lastCheckpointInjectedTs }) {
                    synchronized(this) { lastCheckpointInjectedTs = ts }
                    val ageSec = ageMs / 1000
                    hints.add(
                        "operit.synthetic.checkpoint" to
                            "[Operit检查点] ${ageSec}秒前执行了 ${checkpoint.optString("operation")}" +
                            "（应用 ${checkpoint.optString("packageName")}，参数 ${checkpoint.optJSONObject("parameters")}）；" +
                            "验证：${checkpoint.optString("verification")}。" +
                            "若这是中断后恢复，先核对当前界面与检查点是否一致，不要盲目重做已完成的一步。",
                    )
                }
            }
            if (hints.isEmpty()) return
            val hintArray = JSONArray()
            hints.forEach { hintArray.put(it.second) }
            page.put("automationHints", hintArray)
            val root = page.optJSONObject("uiElements") ?: return
            val children = JSONArray()
            for ((resourceId, text) in hints) {
                children.put(
                    JSONObject()
                        .put("text", text)
                        .put("contentDesc", text)
                        .put("resourceId", resourceId)
                        .put("className", "android.widget.TextView")
                        .put("isClickable", false)
                        .put("bounds", "[0,0][1,1]")
                        .put("children", JSONArray()),
                )
            }
            val existing = root.optJSONArray("children")
            if (existing != null) {
                for (index in 0 until existing.length()) children.put(existing.opt(index))
            }
            root.put("children", children)
        } catch (_: Exception) {
            // Hints are a bonus; the real tree is already in the reply.
        }
    }

    /**
     * Sensitive-action guard (Open-AutoGLM confirmation/take-over idea,
     * Apache-2.0). The tap target is the smallest-area node containing
     * the point that carries an identity (text/desc/resourceId), plus
     * near ancestors (<=4x its area, e.g. the button wrapping an icon)
     * so a container label cannot hide behind a child icon, and a
     * whole-page container cannot false-trigger. Payment/delete/send/
     * authorize-style targets use a confirm state machine: the first
     * attempt is always blocked (a pre-filled user_confirmed does not
     * bypass it) and registers pendingConfirm bound to
     * signature+target+package for 10 minutes; only an identical retry
     * after asking the user is allowed, exactly once (single-use).
     * Login/captcha targets always stop for human take-over.
     */
    private fun checkSensitiveAction(request: JSONObject, page: JSONObject, signature: String) {
        val operation = request.optString("operation")
        val parameters = request.optJSONObject("parameters") ?: JSONObject()
        if (operation == "set_input_text") {
            val texts = pageTexts(page)
            if (texts.any {
                    it.contains("验证码") || it.contains("人机验证") ||
                        it.lowercase().contains("captcha")
                }
            ) {
                throw IllegalStateException(
                    "检测到验证码界面，已停下：请提示用户本人接管输入，不要代填验证码。",
                )
            }
            return
        }
        if (operation !in setOf("tap", "long_press", "double_tap", "click_element")) return

        // Resolve the target identity: coordinates -> smallest node;
        // click_element without coordinates -> its own criteria.
        var targetLabel = ""
        var targetIdentity = ""
        val scanTexts = mutableListOf<String>()
        val scanIds = mutableListOf<String>()
        var x = parameters.optDouble("x", -1.0)
        var y = parameters.optDouble("y", -1.0)
        if ((x < 0 || y < 0) && parameters.optString("bounds").isNotEmpty()) {
            val numbers = Regex("-?\\d+").findAll(parameters.optString("bounds"))
                .map { it.value.toDoubleOrNull() ?: 0.0 }.toList()
            if (numbers.size >= 4) {
                x = (numbers[0] + numbers[2]) / 2
                y = (numbers[1] + numbers[3]) / 2
            }
        }
        if (x >= 0 && y >= 0) {
            class Hit(val area: Double, val text: String, val desc: String, val id: String)
            val hits = mutableListOf<Hit>()
            fun walk(node: JSONObject?) {
                if (node == null || hits.size >= 200) return
                val numbers = Regex("-?\\d+").findAll(node.optString("bounds"))
                    .map { it.value.toDoubleOrNull() ?: 0.0 }.toList()
                if (numbers.size >= 4 && x >= numbers[0] && x <= numbers[2] &&
                    y >= numbers[1] && y <= numbers[3]
                ) {
                    val text = node.optString("text").trim()
                    val desc = node.optString("contentDesc").trim()
                    val id = node.optString("resourceId").trim()
                    val area = (numbers[2] - numbers[0]) * (numbers[3] - numbers[1])
                    if (area > 0 && (text.isNotEmpty() || desc.isNotEmpty() || id.isNotEmpty())) {
                        hits.add(Hit(area, text, desc, id))
                    }
                }
                val children = node.optJSONArray("children") ?: return
                for (index in 0 until children.length()) walk(children.optJSONObject(index))
            }
            walk(page.optJSONObject("uiElements"))
            val target = hits.minByOrNull { it.area } ?: return
            targetLabel = target.text.ifEmpty { target.desc }.ifEmpty { target.id }
            targetIdentity = listOf(target.text, target.desc, target.id)
                .joinToString("|").lowercase()
            for (hit in hits) {
                if (hit.area <= target.area * 4) {
                    if (hit.text.isNotEmpty()) scanTexts.add(hit.text)
                    if (hit.desc.isNotEmpty()) scanTexts.add(hit.desc)
                    if (hit.id.isNotEmpty()) scanIds.add(hit.id)
                }
            }
        } else {
            val text = parameters.optString("text").trim()
            val desc = parameters.optString("contentDesc").trim()
            val id = parameters.optString("resourceId").trim()
            if (text.isEmpty() && desc.isEmpty() && id.isEmpty()) return
            targetLabel = text.ifEmpty { desc }.ifEmpty { id }
            targetIdentity = listOf(text, desc, id).joinToString("|").lowercase()
            if (text.isNotEmpty()) scanTexts.add(text)
            if (desc.isNotEmpty()) scanTexts.add(desc)
            if (id.isNotEmpty()) scanIds.add(id)
        }

        val idTokens = scanIds.flatMap { id ->
            id.lowercase().split(Regex("[^a-z0-9]+")).filter { it.isNotEmpty() }
        }.toSet()
        val idJoined = scanIds.joinToString(" ").lowercase()
        fun matches(words: List<String>, phrases: List<String>, tokens: Set<String>): Boolean =
            scanTexts.any { text -> words.any { text.contains(it) } } ||
                scanTexts.any { text ->
                    val lower = text.lowercase()
                    phrases.any { lower.contains(it) }
                } ||
                idTokens.any { it in tokens } ||
                tokens.any { token -> token.contains('_') && idJoined.contains(token) }

        val isLogin = matches(
            listOf("登录", "验证码", "短信验证", "人机验证", "刷脸", "指纹验证"),
            listOf("log in", "login", "captcha", "verification code"),
            setOf("login", "captcha", "verify_code", "sms_code", "otp"),
        )
        if (isLogin) {
            throw IllegalStateException(
                "检测到登录/验证码入口「$targetLabel」，已停下：请提示用户本人接管，不要代操作登录。",
            )
        }
        val isSensitive = matches(
            listOf(
                "支付", "付款", "删除", "发送", "授权", "转账", "确认订单",
                "立即购买", "下单", "注销", "解绑", "提现", "充值", "退款",
                "提交订单", "确认提交", "购买", "订阅", "开通会员", "续费",
                "扣款", "汇款", "免密支付", "扫码支付", "绑定银行卡",
                "添加银行卡", "修改密码", "重置密码", "卸载", "清除数据",
                "恢复出厂", "格式化", "始终允许", "发布",
            ),
            listOf(
                "pay now", "payment", "checkout", "delete", "send", "authorize",
                "transfer", "purchase", "place order", "confirm order",
                "withdraw", "refund", "uninstall", "subscribe", "reset password",
            ),
            setOf(
                "pay", "payment", "checkout", "delete", "remove", "send",
                "authorize", "auth", "transfer", "purchase", "buy_now",
                "place_order", "submit_order", "confirm_payment", "withdraw",
                "refund", "unsubscribe", "cancel_subscription", "bank_card",
                "reset_password", "uninstall", "erase", "factory_reset",
                "grant_permission", "allow_always",
            ),
        )
        if (!isSensitive) return

        val packageName = page.optString("packageName")
        val now = System.currentTimeMillis()
        val confirmed = synchronized(this) {
            val matchesPending = pendingConfirmSignature == signature &&
                pendingConfirmTarget == targetIdentity &&
                pendingConfirmPackage == packageName &&
                now <= pendingConfirmExpiresAtMs
            if (matchesPending) {
                // Single-use: consume before allowing the tap through.
                pendingConfirmSignature = null
                pendingConfirmTarget = null
                pendingConfirmPackage = null
                pendingConfirmExpiresAtMs = 0L
                true
            } else {
                pendingConfirmSignature = signature
                pendingConfirmTarget = targetIdentity
                pendingConfirmPackage = packageName
                pendingConfirmExpiresAtMs = now + 600_000
                false
            }
        }
        if (confirmed) return
        throw IllegalStateException(
            "敏感操作确认：即将点击「$targetLabel」（应用 $packageName），已拦截且尚未执行。" +
                "请先向用户说明要做什么并取得明确同意；同意后用完全相同的参数原样重试同一次点击" +
                "（不要改坐标/目标，工具支持时可带 user_confirmed=true）。" +
                "本次确认只对这一次点击有效、10分钟内过期；未经用户同意不得直接重试，" +
                "用户不同意就停下汇报。",
        )
    }

    /**
     * After-action verification with polling: re-read the node tree
     * after 350ms; if nothing changed yet, wait another 700ms and
     * re-read once more (slow page transitions are not misreported as
     * no-ops). Attaches a change summary so the model need not spend
     * another round-trip, labels unverified success as possibly not
     * effective, and stores the conclusion for injection into the
     * next get_page_info. Snapshot reads copy display_id/window_id.
     */
    private fun addVerification(response: JSONObject, beforePage: JSONObject?, request: JSONObject) {
        try {
            val beforeTexts = beforePage?.let { pageTexts(it).toSet() } ?: emptySet()
            val beforePkg = beforePage?.optString("packageName") ?: ""
            var afterPage: JSONObject? = null
            var added: List<String> = emptyList()
            var removed: List<String> = emptyList()
            var afterPkg = ""
            var changed = false
            var polls = 0
            for (delayMs in listOf(350L, 700L)) {
                if (automationHaltReason() != null) break
                Thread.sleep(delayMs)
                polls += 1
                afterPage = executeAutomationRaw(
                    JSONObject().put("operation", "get_page_info")
                        .put("parameters", snapshotParameters(request)),
                )
                val afterTexts = pageTexts(afterPage).toSet()
                added = (afterTexts - beforeTexts).take(8)
                removed = (beforeTexts - afterTexts).take(8)
                afterPkg = afterPage.optString("packageName")
                changed = added.isNotEmpty() || removed.isNotEmpty() ||
                    (beforePkg.isNotEmpty() && beforePkg != afterPkg)
                if (changed || beforePage == null) break
            }
            response.put("pageChanged", changed)
            response.put("verificationPolls", polls)
            val conclusion = when {
                beforePage == null -> "操作已执行（无操作前快照，未做变化对比）"
                !changed -> "操作已执行，但两次轮询（350ms+700ms）界面均无变化，可能未生效：请换方法或检查坐标/节点，不要假报成功"
                else -> buildString {
                    append("操作后界面已变化")
                    if (beforePkg.isNotEmpty() && beforePkg != afterPkg) {
                        append("；前台应用 $beforePkg → $afterPkg")
                    }
                    if (added.isNotEmpty()) append("；新出现：${added.joinToString("、")}")
                    if (removed.isNotEmpty()) append("；消失：${removed.joinToString("、")}")
                }
            }
            response.put("verification", conclusion)
            synchronized(this) {
                lastVerificationConclusion = conclusion
                lastVerificationAtMs = System.currentTimeMillis()
            }
        } catch (error: Exception) {
            val conclusion =
                "操作已执行，验证读取失败（${error.message ?: error.javaClass.simpleName}），请自行读界面确认"
            response.put("verification", conclusion)
            synchronized(this) {
                lastVerificationConclusion = conclusion
                lastVerificationAtMs = System.currentTimeMillis()
            }
        }
    }

    /**
     * Transport for one automation request with self-heal, each recovery
     * at most once so a genuinely empty/secure page cannot loop:
     * - dead Binder: read-only operations retry once on a freshly
     *   deployed server; input operations are never replayed (the tap
     *   may already have landed), they fail once with the stale endpoint
     *   cleared so the next step reconnects.
     * - stale window (get_page_info returns no UI tree, or the server
     *   reports the selected window unavailable/closed/without a tree):
     *   refresh the window list, drop a vanished window_id, reconnect
     *   the UI server when the list itself is empty/unreadable, then
     *   retry the read once. The reply carries a windowRecovery note so
     *   the model never mistakes the fallback active window for the
     *   original target.
     */
    private fun executeAutomationRaw(request: JSONObject): JSONObject {
        val operation = request.optString("operation")
        val readOnly = operation in READ_ONLY_OPERATIONS
        var current = request
        var deadRetried = false
        var windowRecovered = false
        var recoveryNote: String? = null
        while (true) {
            val endpoint = synchronized(this) { requireServer() }
            try {
                val data = callAutomation(endpoint, current)
                if (operation == "get_page_info" && !windowRecovered && hasNoUiTree(data)) {
                    windowRecovered = true
                    val (adjusted, note) = recoverStaleWindow(endpoint, current)
                    current = adjusted
                    recoveryNote = note
                    continue
                }
                if (recoveryNote != null) data.put("windowRecovery", recoveryNote)
                return data
            } catch (error: Exception) {
                val dead = error is DeadObjectException || error is RemoteException ||
                    !endpoint.asBinder().isBinderAlive
                if (dead) {
                    forgetServer(endpoint)
                    android.util.Log.w("OperitUiServer", "UI server binder died during $operation", error)
                    if (readOnly && !deadRetried) {
                        deadRetried = true
                        continue
                    }
                    throw IllegalStateException(
                        if (readOnly) "界面服务断连，自动重连后仍失败。${shizukuGuidance()}"
                        else "界面服务断连，已自动清理；为避免重复操作本次未重试，下一步会自动重连。",
                        error,
                    )
                }
                if (operation == "get_page_info" && !windowRecovered && isStaleWindowError(error)) {
                    windowRecovered = true
                    val (adjusted, note) = recoverStaleWindow(endpoint, current)
                    current = adjusted
                    recoveryNote = note
                    continue
                }
                if (windowRecovered && operation == "get_page_info") {
                    throw IllegalStateException(
                        "窗口已失效，自动刷新窗口列表/重连界面服务重试一次后仍读不到界面：" +
                            (error.message ?: error.javaClass.simpleName) +
                            "。请先 list_windows 确认窗口，或如实向用户汇报，不要反复读屏。",
                        error,
                    )
                }
                throw error
            }
        }
    }

    /** One automation round-trip; success=false surfaces as an exception. */
    private fun callAutomation(endpoint: IUiServer, request: JSONObject): JSONObject {
        check(endpoint.asBinder().isBinderAlive) { "界面服务已断连" }
        val descriptor = checkNotNull(endpoint.executeAutomation(request.toString())) {
            "界面服务没有返回数据"
        }
        val response = ParcelFileDescriptor.AutoCloseInputStream(descriptor)
            .bufferedReader(Charsets.UTF_8).use { JSONObject(it.readText()) }
        check(response.getBoolean("success")) { response.getString("error") }
        return response.getJSONObject("data")
    }

    /** True when a page reply carries no usable tree (missing root, or a
     *  childless root with no text/description). A lone labelled node
     *  (e.g. a toast) still counts as a tree. */
    private fun hasNoUiTree(data: JSONObject): Boolean {
        val root = data.optJSONObject("uiElements") ?: return true
        val children = root.optJSONArray("children")
        if (children != null && children.length() > 0) return false
        return root.optString("text").isEmpty() && root.optString("contentDesc").isEmpty()
    }

    /** Server-side stale-window signals from ShellUiAutomation. */
    private fun isStaleWindowError(error: Exception): Boolean {
        val message = error.message ?: return false
        return "no UI tree" in message || "window is unavailable" in message ||
            "window has closed" in message || "refresh list_windows" in message
    }

    /**
     * Prepares the single stale-window retry: refreshes the window list
     * on the current server; a requested window_id that vanished (or a
     * server that must be reconnected, invalidating old ids) is dropped
     * so the retry reads the active window. An empty/unreadable list
     * means the server's semantic connection is stale, so the endpoint
     * is forgotten and requireServer() redeploys/reconnects on retry.
     */
    private fun recoverStaleWindow(
        endpoint: IUiServer,
        request: JSONObject,
    ): Pair<JSONObject, String> {
        val adjusted = JSONObject(request.toString())
        val parameters = adjusted.optJSONObject("parameters") ?: JSONObject().also {
            adjusted.put("parameters", it)
        }
        val requestedId = parameters.opt("window_id")?.toString()
            ?.takeIf { it.isNotEmpty() && it != "null" }
        fun dropWindowId() { if (requestedId != null) parameters.remove("window_id") }
        return try {
            val windows = callAutomation(
                endpoint,
                JSONObject().put("operation", "list_windows").put("parameters", JSONObject()),
            ).optJSONArray("windows") ?: JSONArray()
            val ids = (0 until windows.length()).mapNotNull {
                windows.optJSONObject(it)?.optString("windowId")?.takeIf { id -> id.isNotEmpty() }
            }.toSet()
            when {
                ids.isEmpty() -> {
                    forgetServer(endpoint)
                    dropWindowId()
                    android.util.Log.w("OperitUiServer", "Window list empty; reconnecting UI server")
                    adjusted to "原窗口无界面树且窗口列表为空，已自动重连界面服务并改读当前活动窗口；" +
                        "请核对返回的 packageName，不要假设仍是原窗口。"
                }
                requestedId != null && requestedId !in ids -> {
                    dropWindowId()
                    android.util.Log.w("OperitUiServer", "Window $requestedId vanished; reading active window")
                    adjusted to "原窗口（$requestedId）已失效，已自动刷新窗口列表并改读当前活动窗口；" +
                        "请核对返回的 packageName，不要假设仍是原窗口，需操作原应用时先 list_windows 重新选择。"
                }
                else -> adjusted to "原窗口无界面树，已自动刷新窗口列表并重试一次；" +
                    "若仍为空，该页面可能不暴露节点，改用截图识别，不要凭空点击。"
            }
        } catch (error: Exception) {
            forgetServer(endpoint)
            dropWindowId()
            android.util.Log.w("OperitUiServer", "Window list refresh failed; reconnecting UI server", error)
            adjusted to "原窗口无界面树且窗口列表刷新失败，已自动重连界面服务并改读当前活动窗口；" +
                "请核对返回的 packageName，不要假设仍是原窗口。"
        }
    }

    /** Backend snapshot for settings/diagnostics; never prompts or deploys anything. */
    /**
     * Single UI-automation channel: Shizuku is the default and only
     * channel. The accessibility companion may be used only when the
     * user explicitly turned "无障碍通道" on in Settings
     * (accessibilityEnabled=true, default false). There is no automatic
     * switching or fallback between channels. Legacy configs with
     * shizukuOnlyMode=false had explicitly opted into accessibility.
     */
    fun accessibilityEnabled(): Boolean {
        val candidates = listOf(
            java.io.File(context.filesDir, "app_flutter/assistant_identity.json"),
            java.io.File(context.filesDir, "assistant_identity.json"),
        )
        for (file in candidates) {
            try {
                if (!file.exists()) continue
                val json = JSONObject(file.readText())
                if (json.has("accessibilityEnabled")) {
                    return json.optBoolean("accessibilityEnabled", false)
                }
                return !json.optBoolean("shizukuOnlyMode", true)
            } catch (_: Exception) { }
        }
        return false
    }

    fun backendStatus(): JSONObject = JSONObject()
        .put("accessibilityEnabled", accessibilityEnabled())
        .put("sdkInt", Build.VERSION.SDK_INT)
        .put("shizuku", AndroidPrivilegeAuthorization.shizukuAuthorizationStatus().name)
        .put("rootConsent", AndroidPrivilegeAuthorization.hasRootConsent(context))
        .put("serverAlive", liveServer() != null)
        .put("privilegedAuthorized", isAuthorized())
        .put("guidance", shizukuGuidance())

    /**
     * Minimal no-accessibility validation: reads the active window's node
     * tree through the shell-owned UiAutomation endpoint (the same
     * get_page_info the automation tools use, i.e. the system
     * UiAutomation root of the active window) and returns counts plus a
     * small sample of text/desc/id/clickable/bounds. Bypasses the
     * anti-loop step budget so a user tapping 检测 never eats automation
     * steps. Always returns JSON; failures carry Chinese guidance.
     */
    fun probeNodeTree(): JSONObject {
        val status = backendStatus()
        if (Build.VERSION.SDK_INT < 30) {
            return status.put("ok", false)
                .put("message", if (accessibilityEnabled()) "当前系统只能走无障碍伴侣（Shizuku 界面读取需要 Android 11 或更新版本）。" else "Shizuku 界面读取需要 Android 11 或更新版本。")
        }
        if (!isAuthorized()) {
            return status.put("ok", false)
                .put("message", "还没有可用的 Shizuku/Root 界面读取通道。" + shizukuGuidance())
        }
        return try {
            val page = executeAutomationRaw(
                JSONObject().put("operation", "get_page_info").put("parameters", JSONObject()),
            )
            var nodeCount = 0
            var clickableCount = 0
            var textCount = 0
            val sample = JSONArray()
            fun walk(node: JSONObject?) {
                if (node == null || nodeCount >= 4000) return
                nodeCount += 1
                val text = node.optString("text")
                val desc = node.optString("contentDesc")
                val id = node.optString("resourceId")
                val clickable = node.optBoolean("isClickable", false)
                if (clickable) clickableCount += 1
                if (text.isNotEmpty() || desc.isNotEmpty()) textCount += 1
                if (sample.length() < 15 && (text.isNotEmpty() || desc.isNotEmpty() || id.isNotEmpty() || clickable)) {
                    sample.put(
                        JSONObject()
                            .put("text", text).put("contentDesc", desc).put("resourceId", id)
                            .put("className", node.optString("className"))
                            .put("isClickable", clickable).put("bounds", node.optString("bounds")),
                    )
                }
                val children = node.optJSONArray("children") ?: return
                for (index in 0 until children.length()) walk(children.optJSONObject(index))
            }
            walk(page.optJSONObject("uiElements"))
            status.put("ok", nodeCount > 0)
                .put("backend", if (AndroidPrivilegeAuthorization.isShizukuAuthorized()) "shizuku" else "root")
                .put("packageName", page.optString("packageName"))
                .put("activityName", page.optString("activityName"))
                .put("nodeCount", nodeCount)
                .put("clickableCount", clickableCount)
                .put("textCount", textCount)
                .put("sample", sample)
                .put(
                    "message",
                    if (nodeCount > 0) {
                        "检测成功：已通过 Shizuku 界面服务读到当前窗口 ${page.optString("packageName")} 的节点树" +
                            "（共 $nodeCount 个节点，$clickableCount 个可点击，$textCount 个带文字/描述）。"
                    } else {
                        "界面服务已连通但当前窗口没有返回节点，请切到一个普通应用界面再检测。"
                    },
                )
        } catch (error: Exception) {
            status.put("ok", false)
                .put("message", "检测失败：${error.message ?: error.javaClass.simpleName}。" + shizukuGuidance())
        }
    }

    /** Queries live overlay geometry; a dead server never silently becomes a new session. */
    @Synchronized
    fun windows(): JSONArray {
        check(!released) { "Android window owner has been released" }
        val endpoint = liveServer() ?: return JSONArray()
        return call(endpoint, JSONObject().put("operation", "windows")).getJSONArray("windows")
    }

    /** Sends control to one exact native display belonging to this Host. */
    @Synchronized
    fun control(operation: String, windowId: String, key: String? = null): JSONObject {
        check(!released) { "Android window owner has been released" }
        val request = JSONObject().put("operation", operation).put("windowId", windowId)
        if (key != null) request.put("key", key)
        return call(checkNotNull(liveServer()) { "Android window server has not started" }, request)
    }

    /** Shares a native virtual display directly with the hardware video capture Surface. */
    @Synchronized fun attachVideoSurface(windowId: String, surface: android.view.Surface) {
        check(!released) { "Android window owner has been released" }
        checkNotNull(liveServer()) { "Android window server has not started" }.attachVideoSurface(windowId, surface)
    }

    /** Resolves privileged full-display or window capture without requesting MediaProjection. */
    fun prepareVideo(windowId: String?): JSONObject {
        val parameters = JSONObject()
        if (windowId?.startsWith("display:") == true) parameters.put("display_id", windowId.substring(8).toInt())
        else if (windowId != null) parameters.put("window_id", windowId)
        return executeAutomation(JSONObject().put("operation", "prepare_surface_video").put("parameters", parameters))
    }

    /** Validates a pinned shell capture source on the UI server's semantic worker. */
    fun checkVideo(sourceId: String) {
        executeAutomation(JSONObject().put("operation", "check_surface_video")
            .put("parameters", JSONObject().put("source_id", sourceId)))
    }

    /** Releases a display's video mirror without disturbing its existing native window. */
    @Synchronized fun detachVideoSurface(windowId: String) {
        check(!released) { "Android window owner has been released" }
        checkNotNull(liveServer()) { "Android window server has not started" }.detachVideoSurface(windowId)
    }

    /** Releases only this package's native windows after an explicit stop-app request. */
    @Synchronized
    fun closePackage(packageName: String) {
        check(!released) { "Android window owner has been released" }
        liveServer()?.let { call(it, JSONObject().put("operation", "close_package").put("packageName", packageName)) }
        if (packageName == lastLaunchComponent?.substringBefore('/')) {
            lastLaunchComponent = null
            lastLaunchResult = null
        }
        clearCheckpoint()
        OperationOverlayService.hide(context, bringFront = false)
    }

    /**
     * Automation finished (complete_ui_operation, chat inactive, or
     * app detached all funnel here through focus_window
     * close_windows=true): the popped virtual screen is NOT closed
     * automatically. It stays up after the task ends so the user can
     * review what happened, and only the user closes it — the window
     * chrome menu's Close, an explicit stop-app (closePackage), or
     * the overlay pill's 停止/回对话 for the pill itself. The overlay
     * is likewise left alone instead of hiding and yanking the chat
     * to the front. Only run-scoped state is reset: the resume
     * checkpoint and the launch de-dupe cache, so the next task
     * starts clean and can re-launch the same app on the kept screen.
     */
    @Synchronized
    fun closeWindows() {
        check(!released) { "Android window owner has been released" }
        lastLaunchComponent = null
        lastLaunchResult = null
        clearCheckpoint()
    }

    /** Disposes windows through Host scheduling without blocking Android's lifecycle thread. */
    fun release() {
        released = true
        clearShared(this)
        HostTaskScheduler.execute(Runnable {
            synchronized(this) {
                server?.let { endpoint ->
                    try { call(endpoint, JSONObject().put("operation", "shutdown")) }
                    catch (error: Exception) { android.util.Log.w("OperitUiServer", "Window server shutdown failed", error) }
                }
                server = null
            }
        })
    }

    /** Validates transport errors without launching a replacement for a lost session. */
    private fun call(endpoint: IUiServer, request: JSONObject): JSONObject {
        check(endpoint.asBinder().isBinderAlive) { "界面服务已断连，旧窗口已失效；下一步操作会自动重新部署服务。" }
        val response = try {
            JSONObject(endpoint.execute(request.toString()))
        } catch (error: DeadObjectException) {
            forgetServer(endpoint)
            throw IllegalStateException("界面服务进程已退出，已自动清理断连状态；下一步操作会自动重连，本次窗口操作未重复执行。", error)
        } catch (error: RemoteException) {
            forgetServer(endpoint)
            throw IllegalStateException("界面服务通信中断，已自动清理断连状态；下一步操作会自动重连，本次窗口操作未重复执行。", error)
        }
        check(response.getBoolean("success")) { response.getString("error") }
        return response.getJSONObject("data")
    }

    /** Drops a dead endpoint so the next call redeploys instead of reusing a stale Binder. */
    @Synchronized
    private fun forgetServer(endpoint: IUiServer) {
        if (server === endpoint) server = null
    }

    /**
     * Deploys the UI server with automatic recovery: Shizuku staging in
     * /data/local/tmp first; if that is denied (stale dirs, broken shell
     * identity, Samsung tmp restrictions) it cleans its own stale dirs and
     * retries, then falls back to Root in tmp, then Root staging from the
     * app cache dir. The user is never asked to re-pair Shizuku for a
     * staging failure when another authorized channel can do the job.
     */
    private fun requireServer(): IUiServer {
        check(!released) { "Android window owner has been released" }
        liveServer()?.let { return it }
        check(Build.VERSION.SDK_INT >= 30) { "Native Android windows require Android 11 or newer" }
        val shizuku = AndroidPrivilegeAuthorization.isShizukuAuthorized()
        val root = AndroidPrivilegeAuthorization.hasRootConsent(context)
        if (!shizuku && !root) {
            throw SecurityException("界面读取需要已授权的 Shizuku 或 Root。" + shizukuGuidance())
        }
        val attempts = mutableListOf<Pair<AndroidPrivilegedCommandTarget, String?>>()
        if (shizuku) attempts += AndroidPrivilegedCommandTarget.Shizuku to "/data/local/tmp"
        if (root) {
            attempts += AndroidPrivilegedCommandTarget.RootAuto to "/data/local/tmp"
            attempts += AndroidPrivilegedCommandTarget.RootAuto to null // app cache staging
        }
        if (shizuku && !root) attempts += AndroidPrivilegedCommandTarget.Shizuku to "/data/local/tmp"
        var lastError: Exception? = null
        for ((index, attempt) in attempts.withIndex()) {
            try {
                return deployServer(attempt.first, attempt.second)
            } catch (error: Exception) {
                if (error is InterruptedException) Thread.currentThread().interrupt()
                lastError = error
                android.util.Log.w("OperitUiServer",
                    "UI server deploy attempt ${index + 1}/${attempts.size} (${attempt.first}, ${attempt.second ?: "app-cache"}) failed; auto-recovering", error)
            }
        }
        throw IllegalStateException(
            "界面服务启动失败，已自动尝试清理旧目录、换通道（Shizuku/Root）和换暂存路径仍未成功：${lastError?.message}\n" +
                shizukuGuidance(), lastError)
    }

    /** One deployment attempt on one channel and staging base (null = app cache, Root only). */
    private fun deployServer(target: AndroidPrivilegedCommandTarget, baseDirectory: String?): IUiServer {
        val nonce = UUID.randomUUID().toString()
        val directory = if (baseDirectory != null) "$baseDirectory/operit-ui-$nonce"
            else File(context.cacheDir, "operit-ui-$nonce").absolutePath
        val ready = CompletableFuture<IUiServer>()
        var directoryCreated = false
        var launched = false
        val action = context.packageName + ".UI_SERVER_READY"
        val receiver = object : BroadcastReceiver() {
            /** Accepts only the shell's targeted handoff for this exact deployment. */
            override fun onReceive(context: Context, intent: Intent) {
                if (intent.action != action || intent.getStringExtra("nonce") != nonce) return
                val binder = intent.getBundleExtra("endpoint")?.getBinder("server") ?: return
                ready.complete(IUiServer.Stub.asInterface(binder))
            }
        }
        if (Build.VERSION.SDK_INT >= 33) {
            context.registerReceiver(receiver, IntentFilter(action), Manifest.permission.DUMP, null, Context.RECEIVER_EXPORTED)
        } else {
            @Suppress("DEPRECATION")
            context.registerReceiver(receiver, IntentFilter(action), Manifest.permission.DUMP, null)
        }
        try {
            val archive = context.assets.open("companions/operit-ui-server.jar").use { it.readBytes() }
            if (baseDirectory != null) {
                // Clear only our own stale deployment dirs; a leftover root/shell-owned
                // dir or a full tmp is the usual cause of mkdir being denied.
                runCatching { command(target, "rm -rf /data/local/tmp/operit-ui-* 2>/dev/null; true") }
                command(target, "mkdir -m 700 ${quote(directory)}")
                directoryCreated = true
                val encoded = Base64.encodeToString(archive, Base64.NO_WRAP)
                for (chunk in encoded.chunked(24000)) {
                    command(target, "printf %s ${quote(chunk)} >> ${quote("$directory/server.b64")}")
                }
                command(target, "base64 -d ${quote("$directory/server.b64")} > ${quote("$directory/server.jar")} && " +
                    "chmod 444 ${quote("$directory/server.jar")} && rm ${quote("$directory/server.b64")}")
                if (target != AndroidPrivilegedCommandTarget.Shizuku) {
                    command(target, "chown 2000:2000 ${quote(directory)} ${quote("$directory/server.jar")}")
                }
            } else {
                val dir = File(directory)
                check(dir.mkdirs() || dir.isDirectory) { "无法创建界面服务暂存目录" }
                directoryCreated = true
                File(dir, "server.jar").writeBytes(archive)
                // Shell identity (uid 2000) must traverse to and read the payload;
                // traverse-only on parents, payload owned by shell.
                command(target, "chmod 711 ${quote(context.cacheDir.parentFile?.absolutePath ?: "")} " +
                    "${quote(context.cacheDir.absolutePath)} && chown -R 2000:2000 ${quote(directory)} && " +
                    "chmod 700 ${quote(directory)} && chmod 444 ${quote("$directory/server.jar")}")
            }
            val libraryDirectory = context.applicationInfo.nativeLibraryDir
            val nativeLibrary = "$libraryDirectory/liboperit_flutter_bridge.so"
            val executable = if (Process.is64Bit()) "/system/bin/app_process64" else "/system/bin/app_process32"
            command(target, "CLASSPATH=${quote("$directory/server.jar")} LD_LIBRARY_PATH=${quote(libraryDirectory)} " +
                "$executable / app.operit.uiserver.UiServerMain ${Process.myUid()} ${quote(context.packageName)} " +
                "${quote(nonce)} ${quote(nativeLibrary)} > ${quote("$directory/server.log")} 2>&1 < /dev/null &")
            launched = true
            val endpoint = ready.get(12, TimeUnit.SECONDS)
            check(endpoint.protocolVersion == 4) { "Unsupported Android UI server protocol" }
            val windowSession = Class.forName("android.view.WindowManagerGlobal")
                .getMethod("getWindowSession").invoke(null) as android.os.IInterface
            endpoint.attach(owner, windowSession.asBinder())
            server = endpoint
            return endpoint
        } catch (error: Exception) {
            if (error is InterruptedException) Thread.currentThread().interrupt()
            var diagnostic = ""
            if (launched) {
                try { diagnostic = command(target, "cat ${quote("$directory/server.log")}").trim() }
                catch (diagnosticError: Exception) { error.addSuppressed(diagnosticError) }
            }
            if (directoryCreated) try {
                command(target, "rm -f ${quote("$directory/server.jar")} ${quote("$directory/server.b64")} ${quote("$directory/server.log")} && rmdir ${quote(directory)}")
            } catch (cleanupError: Exception) { error.addSuppressed(cleanupError) }
            throw IllegalStateException("界面服务启动失败（$target, ${baseDirectory ?: "app-cache"}）：$error\n$diagnostic", error)
        } finally { context.unregisterReceiver(receiver) }
    }

    /** Uses existing Root settings and Shizuku shell-identity enforcement for every deployment step. */
    private fun command(target: AndroidPrivilegedCommandTarget, text: String): String {
        val result = AndroidPrivilegedCommandExecutor.execute(context, target, text, timeoutMillis = 15_000,
            rootSettings = AndroidPrivilegeAuthorization.rootExecutionSettings(context))
        check(result.exitCode == 0) { "Android window server command failed: ${result.stderrText()}" }
        return result.stdout.toString(Charsets.UTF_8)
    }

    /** Quotes one opaque argument for the Android system shell. */
    private fun quote(value: String): String = "'" + value.replace("'", "'\\''") + "'"

    companion object {
        /**
         * Task-level automation halt latch. Set by user stop, user
         * takeover, or complete_ui_operation; checked before every
         * automation step (input and read-only alike, so no screenshot
         * or screen read can sneak past). It persists across model
         * rounds and tool-result continuations and is cleared only
         * when the user sends a new message (Dart automationResume).
         */
        @Volatile private var automationHaltReason: String? = null

        fun haltAutomation(reason: String) {
            // First halt wins: a later complete must not rewrite a
            // user stop/takeover into a normal completion.
            if (automationHaltReason == null) automationHaltReason = reason
        }

        fun clearAutomationHalt() {
            automationHaltReason = null
        }

        fun automationHaltReason(): String? = automationHaltReason

        fun checkAutomationNotHalted() {
            when (automationHaltReason) {
                null -> Unit
                "takeover" -> error(
                    "用户已接管：自动执行已暂停，禁止再调用任何界面工具（包括截图/读屏），" +
                        "不要跟用户抢操作。立即回复用户说明已暂停，等用户发新消息再继续。",
                )
                "completed" -> error(
                    "本次界面操作已完成并结束：禁止再调用任何界面工具（包括截图/读屏重复确认），" +
                        "立即回复用户汇报结果。只有用户发新消息才能开始新任务。",
                )
                else -> error(
                    "用户已点停止：本任务已终止，禁止再调用任何界面工具（包括截图/读屏），" +
                        "立即回复用户说明已停止，不要争辩、不要自动恢复。" +
                        "只有用户发新消息才能开始新任务。",
                )
            }
        }

        /** Cleanup operations still allowed after a halt. */
        private val HALT_EXEMPT_OPERATIONS = setOf(
            "complete_ui_operation", "close_windows", "close_package",
        )

        /** Operations safe to replay once after a dead-Binder reconnect. */
        private val READ_ONLY_OPERATIONS = setOf(
            "get_page_info", "list_windows", "list_displays", "get_window_frame",
            "capture_screenshot",
        )

        /** Input operations that get snapshot/verify/danger checks. */
        private val INPUT_OPERATIONS = setOf(
            "tap", "long_press", "double_tap", "click_element", "swipe",
            "set_input_text", "press_key",
        )

        /** Operations that end an automation run and clear the checkpoint. */
        private val COMPLETE_OPERATIONS = setOf(
            "complete_ui_operation", "close_windows", "close_package",
        )

        /** Parameters ignored by the normalized step signature. */
        private val VOLATILE_PARAMETER_KEYS = setOf(
            "user_confirmed", "timestamp", "request_id", "requestId",
        )

        /** Coordinate parameters rounded to 10px in the signature. */
        private val COORDINATE_KEYS = setOf(
            "x", "y", "start_x", "start_y", "end_x", "end_y",
        )

        @Volatile private var sharedInstance: AndroidUiServer? = null

        /**
         * One process-wide server owner, so the settings probe and the
         * automation host share the same shell UiAutomation endpoint
         * instead of deploying a second competing server process.
         */
        fun shared(context: Context): AndroidUiServer {
            sharedInstance?.let { if (!it.released) return it }
            return synchronized(this) {
                val current = sharedInstance
                if (current != null && !current.released) current
                else AndroidUiServer(context.applicationContext).also { sharedInstance = it }
            }
        }

        /** Drops the shared owner when it is released so the next probe redeploys cleanly. */
        internal fun clearShared(instance: AndroidUiServer) {
            synchronized(this) { if (sharedInstance === instance) sharedInstance = null }
        }

        /**
         * Chinese recovery guidance for the two Shizuku states that look
         * identical from the automation side: not running / pairing
         * certificate expired, and running but not authorized. Android
         * gives no separate "certificate expired" signal through
         * pingBinder, so both are named honestly instead of guessed.
         */
        fun shizukuGuidance(): String = when (AndroidPrivilegeAuthorization.shizukuAuthorizationStatus()) {
            ShizukuAuthorizationStatus.Authorized ->
                "Shizuku 已授权；若仍失败，多半是界面服务进程被系统回收，重新点一次检测会自动重连。"
            ShizukuAuthorizationStatus.Missing ->
                "Shizuku 正在运行但还没授权给本应用：打开 Shizuku，在授权管理里允许 Operit2，再回来检测。无需开启无障碍。"
            ShizukuAuthorizationStatus.Unavailable ->
                "Shizuku 未运行，或无线调试配对证书已过期：打开 Shizuku（或本应用内嵌 Shizuku）重新启动/重新配对" +
                    "（配对码在系统设置→开发者选项→无线调试里获取；三星请保持无线调试开启，重启后通常要重新配对）。" +
                    "配对成功后回来再点检测，全程不需要开启无障碍。"
        }
    }
}
