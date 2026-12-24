//
//  LCJITLessDiagnose.swift
//  LiveContainerSwiftUI
//
//  Created by s s on 2024/12/19.
//
import SwiftUI

struct LCEntitlementView : View {
    @State var isLiveProcess: Bool
    @State var loaded = false
    @State var entitlementReadSuccess = false
    
    @State var teamId : String?
    @State var getTaskAllow = false
    @State var keyChainAccessGroup = false
    @State var correctBundleId : String?
    @State var isBundleIdCorrect = false
    @State var appGroup = false
    
    @State var entitlementContent = "Failed to Load Entitlement."
    
    var body: some View {
        if loaded {
            Form {
                Section {
                    if !isLiveProcess {
                        HStack {
                            Text("lc.jitlessDiag.bundleId".loc)
                            Spacer()
                            Text(Bundle.main.bundleIdentifier ?? "lc.common.unknown".loc)
                                .foregroundStyle(entitlementReadSuccess && teamId != nil ? (isBundleIdCorrect ? .green : .red): .gray)
                                .textSelection(.enabled)
                        }
                    }
                    if entitlementReadSuccess {
                        if !isLiveProcess && !isBundleIdCorrect && teamId != nil {
                            HStack {
                                Text("lc.jitlessDiag.bundleIdExpected".loc)
                                Spacer()
                                Text(correctBundleId ?? "lc.common.unknown".loc)
                                    .foregroundStyle(.gray)
                            }
                        }
                        HStack {
                            Text("lc.jitlessDiag.teamId".loc)
                            Spacer()
                            Text(teamId ?? "lc.common.unknown".loc)
                                .foregroundStyle(.gray)
                        }
                        HStack {
                            Text("get-task-allow")
                            Spacer()
                            Text(getTaskAllow ? "lc.common.yes".loc : "lc.common.no".loc)
                                .foregroundStyle(getTaskAllow ? .green : .red)
                        }
                        HStack {
                            Text("com.apple.security.application-groups \("lc.common.correct".loc)")
                            Spacer()
                            Text(appGroup ? "lc.common.yes".loc : "lc.common.no".loc)
                                .foregroundStyle(appGroup ? .green : .red)
                        }
                        HStack {
                            Text("keychain-access-groups \("lc.common.correct".loc)")
                            Spacer()
                            Text(keyChainAccessGroup ? "lc.common.yes".loc : "lc.common.no".loc)
                                .foregroundStyle(keyChainAccessGroup ? .green : .red)
                        }

                    }
                }

                
                Section {
                    Button {
                        UIPasteboard.general.string = entitlementContent
                    } label: {
                        Text("lc.common.copy".loc)
                    }
                    Text(entitlementContent)
                        .font(.system(.subheadline, design: .monospaced))
                }
            }
            .navigationTitle(isLiveProcess ? "LiveProcess Entitlements" : "LiveContainer Entitlements")
            .navigationBarTitleDisplayMode(.inline)
        } else {
            Text("lc.common.loading".loc)
                .onAppear() {
                    onAppear()
                }
        }
    }
    
    func onAppear() {
        if loaded {
            return
        }
        
        defer {
            loaded = true
        }
        
        let executablePath: String?
        
        if !isLiveProcess {
            executablePath = Bundle.main.executablePath
        } else {
            executablePath = Bundle.main.builtInPlugInsURL?.appendingPathComponent("LiveProcess.appex/LiveProcess").path
            if let executablePath, !FileManager.default.fileExists(atPath: executablePath) {
                entitlementContent = "LiveProcess is not installed."
                return
            }
        }

        guard let entitlementXML = getExecutableEntitlementXML(executablePath) else {
            entitlementContent = "Failed to load entitlement."
            return
        }
        entitlementContent = entitlementXML
        
        var format = PropertyListSerialization.PropertyListFormat.xml
        guard let entitlementDict = try? PropertyListSerialization.propertyList(from: entitlementXML.data(using: .utf8) ?? Data(), format: &format) as? [String : AnyObject] else {
            return
        }
        entitlementReadSuccess = true
        let entitlementTeamId = entitlementDict["com.apple.developer.team-identifier"] as? String
        teamId = entitlementTeamId
        if let entitlementTeamId {
            if let appGroups = entitlementDict["com.apple.security.application-groups"] as? Array<String> {
                if appGroups.count > 0 {
                    appGroup = true
                }
            }
            if let keyChainAccessGroups = entitlementDict["keychain-access-groups"] as? Array<String> {
                var notFound = true
                if keyChainAccessGroups.contains("\(entitlementTeamId).com.kdt.livecontainer.shared") {
                    notFound = false
                    for i in 1..<SharedModel.keychainAccessGroupCount {
                        if !keyChainAccessGroups.contains("\(entitlementTeamId).com.kdt.livecontainer.shared.\(i)") {
                            notFound = true
                            continue
                        }
                    }
                }
                keyChainAccessGroup = !notFound
            }
        }
        if let appIdentifier = entitlementDict["application-identifier"] as? String, appIdentifier.count > 11 {
            let startIndex = appIdentifier.index(appIdentifier.startIndex, offsetBy: 11)
            correctBundleId = String(appIdentifier[startIndex...])
            if let bundleId = Bundle.main.bundleIdentifier {
                isBundleIdCorrect = bundleId == correctBundleId
            }
        }
        
        getTaskAllow = entitlementDict["get-task-allow"] as? Bool ?? false

    }
    
}

struct LCJITLessDiagnoseView : View {
    @State private var groupCheck = ""
    @State private var validationID = UUID()
    @State var loaded = false
    @State var appGroupId = "Unknown"
    @State var appGroupIdColor : Color = .gray
    @State var store : Store = .SideStore
    @State var certificateDataFound = false
    @State var certificatePasswordFound = false
    @State var appGroupAccessible = false
    @State var certTeamId : String?
    @State var expectedTeamId : String?
    @State var certLastUpdateDateStr : String? = nil
    @State var certificateStatus : Int = -1
    @State var certificateValidateUntil : String? = nil
    
    @State var isJITLessTestInProgress = false
    
    @State var errorShow = false
    @State var errorInfo = ""
    @State var successShow = false
    @State var successInfo = ""
    
    @EnvironmentObject private var sharedModel : SharedModel
    
    let storeName = LCUtils.getStoreName()
    
    var body: some View {
        if loaded {
            Form {
                Section {
                    HStack {
                        Text("lc.jitlessDiag.bundleId".loc)
                        Spacer()
                        Text(Bundle.main.bundleIdentifier ?? "lc.common.unknown".loc)
                            .foregroundStyle(.gray)
                            .textSelection(.enabled)
                    }

                    HStack {
                        Text("lc.jitlessDiag.appGroupId".loc)
                        Spacer()
                        Text(appGroupId)
                            .foregroundStyle(appGroupIdColor)
                    }
                    HStack {
                        Text("lc.jitlessDiag.appGroupAccessible".loc)
                        Spacer()
                        Text(appGroupAccessible ? "lc.common.yes".loc : "lc.common.no".loc)
                            .foregroundStyle(appGroupAccessible ? .green : .red)
                    }
                    HStack {
                        Text("lc.jitlessDiag.store".loc)
                        Spacer()
                        if store == .AltStore {
                            Text("AltStore")
                                .foregroundStyle(.gray)
                        } else if store == .SideStore {
                            Text("SideStore")
                                .foregroundStyle(.gray)
                        } else if store == .ADP {
                            Text("lc.common.ADP".loc)
                                .foregroundStyle(.gray)
                        } else {
                            Text("lc.common.unknown".loc)
                                .foregroundStyle(.gray)
                        }
                        
                    }
                    NavigationLink {
                        LCEntitlementView(isLiveProcess: false)
                    } label: {
                        Text("LiveContainer Entitlements".loc)
                    }
                    if sharedModel.multiLCStatus == 0 {
                        NavigationLink {
                            LCEntitlementView(isLiveProcess: true)
                        } label: {
                            Text("LiveProcess Entitlements".loc)
                        }
                        Text(groupCheck).font(.footnote).foregroundStyle(.secondary)
                    }
                }
                    
                Section() {
                    HStack {
                        Text("lc.jitlessDiag.certDataFound".loc)
                        Spacer()
                        Text(certificateDataFound ? "lc.common.yes".loc : "lc.common.no".loc)
                            .foregroundStyle(certificateDataFound ? .green : .red)
                        
                    }
                    HStack {
                        Text("lc.jitlessDiag.certPassFound".loc)
                        Spacer()
                        Text(certificatePasswordFound ? "lc.common.yes".loc : "lc.common.no".loc)
                            .foregroundStyle(certificatePasswordFound ? .green : .red)
                    }
                    
                    HStack {
                        Text("lc.jitlessDiag.certLastUpdate".loc)
                        Spacer()
                        if let certLastUpdateDateStr {
                            Text(certLastUpdateDateStr)
                                .foregroundStyle(.green)
                        } else {
                            Text("lc.common.unknown".loc)
                                .foregroundStyle(.red)
                        }
                        
                    }
                    if certificateDataFound && certTeamId != nil && certTeamId != expectedTeamId {
                        HStack {
                            Text("lc.jitlessDiag.expectedTeamId".loc)
                            Spacer()
                            Text(expectedTeamId ?? "lc.common.unknown".loc)
                                .foregroundStyle(.gray)
                        }
                    }
                    if certificateDataFound {
                        HStack {
                            Text("lc.jitlessDiag.certTeamId".loc)
                            Spacer()
                            Text(certTeamId ?? "lc.common.unknown".loc)
                                .foregroundStyle(certTeamId != nil && certTeamId == expectedTeamId ? .green : .red)
                        }
                        HStack {
                            Text("lc.jitlessDiag.certificateStatus".loc)
                            Spacer()
                            Text(certificateStatus == -1 ? "lc.jitlessDiag.checking".loc : getStatusText(status: certificateStatus))
                                .foregroundStyle(certificateStatus == 0 ? .green : .red)
                        }
                        HStack {
                            Text("lc.jitlessDiag.certificateValidateUntil".loc)
                            Spacer()
                            Text(certificateValidateUntil != nil ? certificateValidateUntil! : "lc.common.unknown".loc)
                                .foregroundStyle(certificateStatus == 0 ? .green : .red)
                        }
                    }
                    
                }
                                
                Section {
                    Button {
                        testJITLessMode()
                    } label: {
                        Text("lc.settings.testJitLess".loc)
                    }
                    .disabled(isJITLessTestInProgress)
                    
                    Button {
                        getHelp()
                    } label: {
                        // we apply a super cool rainbow effect so people will never miss this button
                        Text("lc.jitlessDiag.getHelp".loc)
                            .bold()
                            .rainbow()
                    }
                }

            }
            .navigationTitle("lc.settings.jitlessDiagnose".loc)
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
                onAppear()
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        onAppear()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    
                }
            }
            .alert("lc.common.error".loc, isPresented: $errorShow){
            } message: {
                Text(errorInfo)
            }
            .alert("lc.common.success".loc, isPresented: $successShow){
            } message: {
                Text(successInfo)
            }
            
        } else {
            Text("lc.common.loading".loc)
                .onAppear() {
                    onAppear()
                }
        }

    }
    
    // Compare declarations only. An extension's runtime access cannot be tested by the host.
    private func checkExtensionGroup(_ embedded: Bundle?) -> String {
        guard let url = embedded?.executableURL,
              FileManager.default.fileExists(atPath: url.path) else {
            return "未安装 LiveProcess。请在签名时保留多任务扩展。"
        }
        guard appGroupAccessible else { return "主程序无法访问应用组，请检查重签时保留的 App Groups。" }
        guard let xml = getExecutableEntitlementXML(url.path),
              let values = try? PropertyListSerialization.propertyList(from: Data(xml.utf8), format: nil) as? [String: Any] else {
            return "无法读取 LiveProcess 的签名权限，暂时无法比较应用组。"
        }
        let groups = values["com.apple.security.application-groups"] as? [String] ?? []
        guard groups.contains(appGroupId) else {
            return "LiveProcess 未声明主程序正在使用的应用组。请使用同一签名团队，保留扩展及共享 App Groups 后重签。"
        }
        return "LiveProcess 声明了主程序使用的应用组。下方测试只验证主程序，扩展实际访问仍需多任务启动验证。"
    }

    func onAppear() {
        defer { loaded = true }
        validationID = UUID()
        certLastUpdateDateStr = nil
        certTeamId = nil
        certificateValidateUntil = nil
        certificateStatus = 2
        expectedTeamId = nil
        let teamId = LCSharedUtils.teamIdentifier() ?? ""
        if !teamId.isEmpty { expectedTeamId = teamId }
        
        if let fetchedAppGroupId = LCSharedUtils.appGroupID(), fetchedAppGroupId != "Unknown" {
            appGroupId = fetchedAppGroupId
            if UserDefaults.sideStoreExist() {
                if fetchedAppGroupId == "group.com.SideStore.SideStore." + teamId {
                    appGroupIdColor = .green
                } else {
                    appGroupIdColor = .orange
                }
            } else {
                appGroupIdColor = .green
            }
        } else {
            appGroupId = "lc.common.unknown".loc
            appGroupIdColor = .red
        }
        
        store = LCUtils.store()
        appGroupAccessible = LCSharedUtils.appGroupPath() != nil
        if sharedModel.multiLCStatus == 0 {
            let embedded = Bundle.main.builtInPlugInsURL.flatMap { Bundle(url: $0.appendingPathComponent("LiveProcess.appex")) }
            let version = embedded?.infoDictionary?["CFBundleShortVersionString"] as? String ?? "—"
            let host = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "—"
            groupCheck = "LiveContainer \(host) · LiveProcess.appex \(version)\n" + checkExtensionGroup(embedded)
        }
        certificateDataFound = LCUtils.certificateData() != nil
        certificatePasswordFound = LCSharedUtils.certificatePassword() != nil
        if let lastUpdateDate = LCUtils.appGroupUserDefault.object(forKey: "LCCertificateUpdateDate") as? Date {
            let formatter1 = DateFormatter()
            formatter1.dateStyle = .short
            formatter1.timeStyle = .medium
            certLastUpdateDateStr = formatter1.string(from: lastUpdateDate)
        }
        if certificateDataFound && certificatePasswordFound {
            validateCertificate()
        }
    }
    
    func testJITLessMode() {
        if LCUtils.certificateData() == nil || LCSharedUtils.certificatePassword() == nil {
            errorInfo = "lc.settings.error.certNotImported".loc
            errorShow = true
            return;
        }

        isJITLessTestInProgress = true
        LCUtils.validateJITLessSetup { success, error in
            if success {
                successInfo = "lc.jitlessSetup.success".loc + (groupCheck.isEmpty ? "" : "\n\n" + groupCheck)
                successShow = true
            } else {
                errorInfo = "lc.jitlessSetup.error.testLibLoadFailed %@ %@ %@".localizeWithFormat(storeName, storeName, storeName) + "\n" + (error?.localizedDescription ?? "")
                errorShow = true
            }
            isJITLessTestInProgress = false
        }
    
    }
    
    func getHelp() {
        UIApplication.shared.open(URL(string: "https://livecontainer.github.io/docs/faq/jit-less-mode-setup")!)
    }
    
    func validateCertificate() {
        let current = validationID
        certificateStatus = -1
        certificateValidateUntil = nil
        certTeamId = nil
        LCUtils.validateCertificate { status, date, ou, error in
            guard validationID == current else { return }
            certificateStatus = Int(status)
            if let date {
                let formatter = DateFormatter()
                formatter.dateStyle = .short
                formatter.timeStyle = .medium
                certificateValidateUntil = formatter.string(from: date)
            }
            certTeamId = ou
            if let error {
                errorInfo = "\(error.localizedDescription), code: \((error as NSError).code)"
                errorShow = true
            }
        }
    }
    
    func getStatusText(status: Int) -> String {
        switch status {
        case 0:
            return "lc.jitlessDiag.certificateValid".loc
        case 1:
            return "lc.jitlessDiag.certificateRevoked".loc
        default:
            return "lc.common.unknown".loc
        }
    }
}
