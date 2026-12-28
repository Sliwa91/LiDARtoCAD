import SwiftUI
import ARKit
import RealityKit
import SceneKit
import AVFoundation
import Photos
import CoreLocation
import UniformTypeIdentifiers
import Compression

// MARK: - 1. Twindo-Style Data Models
enum TwinPinCategory: String, CaseIterable, Identifiable, Codable {
    case issue      = "Issue / Snag"
    case asset      = "Equipment / Asset"
    case meter      = "Meter / Panel"
    case dimension  = "Measurement"
    case progress   = "Progress Note"
    case safety     = "Safety / Hazard"
    
    var id: String { rawValue }
    
    var symbolName: String {
        switch self {
        case .issue:     return "exclamationmark.triangle.fill"
        case .asset:     return "cube.box.fill"
        case .meter:     return "bolt.circle.fill"
        case .dimension: return "ruler.fill"
        case .progress:  return "checkmark.seal.fill"
        case .safety:    return "shield.lefthalf.filled"
        }
    }
    
    var badgeColor: Color {
        switch self {
        case .issue:     return .orange
        case .asset:     return .blue
        case .meter:     return .yellow
        case .dimension: return .cyan
        case .progress:  return .green
        case .safety:    return .red
        }
    }
}

struct SpatialPin: Identifiable, Codable {
    var id: UUID = UUID()
    var title: String
    var note: String
    var category: TwinPinCategory
    var posX: Float
    var posY: Float
    var posZ: Float
    var timestamp: Date = Date()
    var photoFilename: String? = nil
    
    var position: SIMD3<Float> {
        SIMD3<Float>(posX, posY, posZ)
    }
}

struct TwinMeasurement: Identifiable, Codable {
    var id: UUID = UUID()
    var label: String
    var startX: Float; var startY: Float; var startZ: Float
    var endX: Float;   var endY: Float;   var endZ: Float
    var timestamp: Date = Date()
    
    var distanceMeters: Float {
        let a = SIMD3<Float>(startX, startY, startZ)
        let b = SIMD3<Float>(endX, endY, endZ)
        return simd_distance(a, b)
    }
    
    var distanceFeetInches: String {
        let totalInches = Int((distanceMeters * 39.3700787).rounded())
        return "\(totalInches / 12)'-\(totalInches % 12)\""
    }
}

struct TwinPhoto: Identifiable, Codable {
    var id: UUID = UUID()
    var filename: String
    var posX: Float; var posY: Float; var posZ: Float
    var timestamp: Date = Date()
}

struct TwinCaptureManifest: Codable {
    var version: Int = 1
    var projectName: String
    var scanName: String
    var capturedAt: Date
    var latitude: Double?
    var longitude: Double?
    var meshVertexCount: Int
    var meshFaceCount: Int
    var pins: [SpatialPin]
    var measurements: [TwinMeasurement]
    var photos: [TwinPhoto]
    var worldMapIncluded: Bool
}

struct SavedTwinScan: Identifiable {
    let id: UUID
    var name: String
    var projectName: String
    var timestamp: Date
    var directoryURL: URL
    var objURL: URL?
    var worldMapURL: URL?
    var pins: [SpatialPin]
    var measurements: [TwinMeasurement]
    var photos: [TwinPhoto]
    var vertexCount: Int
    var faceCount: Int
    
    var zipFilename: String {
        "\(name.replacingOccurrences(of: " ", with: "_"))_TwinPack.zip"
    }
}

enum CaptureToolMode: String, CaseIterable, Identifiable {
    case scan    = "Scan Mesh"
    case pin     = "Drop Pin"
    case measure = "Measure"
    case photo   = "3D Photo"
    
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .scan:    return "viewfinder"
        case .pin:     return "mappin.and.ellipse"
        case .measure: return "ruler"
        case .photo:   return "camera.fill"
        }
    }
}

// MARK: - 2. App Entry Point
@main
struct LiDARtoCADApp: App {
    var body: some SwiftUI.Scene {
        WindowGroup {
            TwinMainView()
        }
    }
}

// MARK: - 3. Main Capture & Review UI
struct TwinMainView: View {
    @StateObject private var controller = TwinCaptureController()
    @State private var showScansDrawer = false
    @State private var showPinComposer = false
    @State private var pendingPinPosition: SIMD3<Float>? = nil
    @State private var showShareSheet = false
    @State private var shareURL: URL? = nil
    @State private var showMeshOverlay = true
    @State private var showNewScanSheet = false
    
    var body: some View {
        ZStack {
            ARScanViewContainer(
                arView: controller.arView,
                showMesh: showMeshOverlay && controller.isScanning
            ) { tapPoint in
                controller.handleScreenTap(at: tapPoint) { hitPos in
                    pendingPinPosition = hitPos
                    showPinComposer = true
                }
            }
            .edgesIgnoringSafeArea(.all)
            
            VStack(spacing: 10) {
                // Top Status & Navigation Bar
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(controller.activeProjectName) / \(controller.activeScanName)")
                            .font(.caption.bold())
                            .foregroundColor(.white)
                        Text(controller.statusMessage)
                            .font(.caption2)
                            .foregroundColor(.white.opacity(0.85))
                            .lineLimit(2)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(.ultraThinMaterial)
                    .cornerRadius(12)
                    
                    Spacer()
                    
                    if controller.isScanning {
                        Button {
                            showMeshOverlay.toggle()
                        } label: {
                            Image(systemName: showMeshOverlay ? "square.grid.3x3.fill" : "square.grid.3x3")
                                .font(.body.bold())
                                .padding(10)
                                .background(showMeshOverlay ? Color.cyan : Color.black.opacity(0.6))
                                .foregroundColor(.white)
                                .cornerRadius(12)
                        }
                    }
                    
                    Button {
                        showScansDrawer = true
                    } label: {
                        Label("Twins (\(controller.savedScans.count))", systemImage: "folder.fill")
                            .font(.caption.bold())
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .background(Color.blue.opacity(0.9))
                            .foregroundColor(.white)
                            .cornerRadius(12)
                    }
                }
                .padding(.horizontal)
                .padding(.top, 50)
                
                // Live Telemetry Strip when scanning
                if controller.isScanning {
                    HStack(spacing: 14) {
                        Label("\(controller.liveVertexCount) pts", systemImage: "circle.grid.3x3")
                        Label("\(controller.currentPins.count) pins", systemImage: "mappin")
                        Label("\(controller.currentMeasurements.count) dims", systemImage: "ruler")
                        Label("\(controller.currentPhotos.count) pics", systemImage: "photo")
                    }
                    .font(.caption2.monospacedDigit().bold())
                    .foregroundColor(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Color.black.opacity(0.6))
                    .cornerRadius(16)
                }
                
                // Mode Picker while scanning
                if controller.isScanning && !controller.isPaused {
                    HStack(spacing: 8) {
                        ForEach(CaptureToolMode.allCases) { mode in
                            Button {
                                controller.toolMode = mode
                                if mode == .measure {
                                    controller.pendingMeasureStart = nil
                                }
                            } label: {
                                VStack(spacing: 3) {
                                    Image(systemName: mode.icon)
                                        .font(.caption.bold())
                                    Text(mode.rawValue)
                                        .font(.caption2.bold())
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 8)
                                .background(controller.toolMode == mode ? Color.orange : Color.black.opacity(0.55))
                                .foregroundColor(.white)
                                .cornerRadius(10)
                            }
                        }
                    }
                    .padding(.horizontal)
                }
                
                Spacer()
                
                // Bottom Controls
                VStack(spacing: 10) {
                    if !controller.isScanning {
                        Button {
                            showNewScanSheet = true
                        } label: {
                            Label("Start LiDAR Digital Twin Capture", systemImage: "camera.metering.matrix")
                        }
                        .buttonStyle(TwinActionButtonStyle(color: .green))
                    } else {
                        if controller.toolMode == .photo {
                            Button {
                                controller.captureSpatialPhoto()
                            } label: {
                                Label("Snap Spatial Photo", systemImage: "camera.circle.fill")
                            }
                            .buttonStyle(TwinActionButtonStyle(color: .cyan))
                        }
                        
                        HStack(spacing: 12) {
                            Button(controller.isPaused ? "Resume" : "Pause") {
                                controller.togglePause()
                            }
                            .buttonStyle(TwinActionButtonStyle(color: .yellow))
                            
                            Button("Finish & Save Twin") {
                                controller.finishAndSaveCurrentScan()
                            }
                            .buttonStyle(TwinActionButtonStyle(color: .red))
                        }
                    }
                }
                .padding(.horizontal)
                .padding(.bottom, 38)
            }
        }
        .sheet(isPresented: $showPinComposer) {
            if let pos = pendingPinPosition {
                PinComposerSheet { title, note, category in
                    controller.addPin(title: title, note: note, category: category, at: pos)
                    pendingPinPosition = nil
                }
            }
        }
        .sheet(isPresented: $showScansDrawer) {
            SavedTwinsSheet(
                controller: controller,
                onExportZIP: { scan in
                    if let zipURL = controller.exportTwinZipPackage(for: scan) {
                        showScansDrawer = false
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                            shareURL = zipURL
                            showShareSheet = true
                        }
                    }
                },
                onExportBulkZIP: { scansToExport, archiveName in
                    if let zipURL = controller.exportBulkZipPackage(for: scansToExport, archiveName: archiveName) {
                        showScansDrawer = false
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                            shareURL = zipURL
                            showShareSheet = true
                        }
                    }
                },
                onContinueScan: { scan in
                    showScansDrawer = false
                    controller.continueExistingScan(scan)
                },
                onExportDXF: { scan in
                    if let dxfURL = controller.exportTwinDXF(for: scan) {
                        showScansDrawer = false
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                            shareURL = dxfURL
                            showShareSheet = true
                        }
                    }
                },
                onExportSolidDXF: { scan in
                    if let solidURL = controller.exportTwinSolidDXF(for: scan) {
                        showScansDrawer = false
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                            shareURL = solidURL
                            showShareSheet = true
                        }
                    }
                }
            )
        }
        .sheet(isPresented: $showNewScanSheet) {
            NewScanSetupSheet(
                existingProjects: controller.allProjectNames,
                defaultProject: controller.activeProjectName,
                defaultScanName: controller.suggestedNextScanName()
            ) { scanName, projectName in
                controller.startNewScan(name: scanName, projectName: projectName)
            }
        }
        .sheet(isPresented: $showShareSheet) {
            if let url = shareURL {
                TwinShareSheet(items: [url])
            }
        }
    }
}

// MARK: - 4. Pin Composer Sheet
struct PinComposerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var note = ""
    @State private var category: TwinPinCategory = .asset
    var onSave: (String, String, TwinPinCategory) -> Void
    
    var body: some View {
        NavigationView {
            Form {
                Section(header: Text("Pin Category")) {
                    Picker("Category", selection: $category) {
                        ForEach(TwinPinCategory.allCases) { cat in
                            Label(cat.rawValue, systemImage: cat.symbolName).tag(cat)
                        }
                    }
                }
                Section(header: Text("Details")) {
                    TextField("Title (e.g. Panel LP-1, Crack, Valve V4)", text: $title)
                    TextField("Field Note / Observation", text: $note, axis: .vertical)
                        .lineLimit(3...6)
                }
            }
            .navigationTitle("Add 3D Spatial Pin")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Drop Pin") {
                        let finalTitle = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            ? category.rawValue
                            : title.trimmingCharacters(in: .whitespacesAndNewlines)
                        onSave(finalTitle, note.trimmingCharacters(in: .whitespacesAndNewlines), category)
                        dismiss()
                    }
                }
            }
        }
    }
}


// MARK: - 4b. New Scan Naming & Project Folder Sheet
struct NewScanSetupSheet: View {
    @Environment(\.dismiss) private var dismiss
    let existingProjects: [String]
    @State private var scanName: String
    @State private var selectedProject: String
    @State private var newProjectName: String = ""
    @State private var isCreatingNewProject: Bool = false
    var onStart: (String, String) -> Void
    
    init(existingProjects: [String], defaultProject: String, defaultScanName: String, onStart: @escaping (String, String) -> Void) {
        self.existingProjects = existingProjects
        self._scanName = State(initialValue: defaultScanName)
        self._selectedProject = State(initialValue: defaultProject)
        self.onStart = onStart
    }
    
    var body: some View {
        NavigationView {
            Form {
                Section(header: Text("Scan Name")) {
                    TextField("e.g. Substation_Room_A", text: $scanName)
                }
                Section(header: Text("Project Folder")) {
                    Toggle("Create New Project", isOn: $isCreatingNewProject)
                    if isCreatingNewProject {
                        TextField("New Project Name", text: $newProjectName)
                            .textInputAutocapitalization(.words)
                    } else if !existingProjects.isEmpty {
                        Picker("Select Project", selection: $selectedProject) {
                            ForEach(existingProjects, id: \.self) { proj in
                                Text(proj).tag(proj)
                            }
                        }
                    }
                }
            }
            .navigationTitle("New LiDAR Scan")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Start Scan") {
                        let cleanScan = TwinCaptureController.sanitizeName(scanName, fallback: "Twin_01")
                        let rawProj = isCreatingNewProject ? newProjectName : selectedProject
                        let cleanProj = TwinCaptureController.sanitizeName(rawProj, fallback: "Default Project")
                        onStart(cleanScan, cleanProj)
                        dismiss()
                    }
                }
            }
        }
    }
}

// MARK: - 4c. Rename Scan / Move Project Folder Sheet
struct EditScanSheet: View {
    @Environment(\.dismiss) private var dismiss
    let scan: SavedTwinScan
    let existingProjects: [String]
    @State private var scanName: String
    @State private var selectedProject: String
    @State private var newProjectName: String = ""
    @State private var isCreatingNewProject: Bool = false
    var onSave: (String, String) -> Void
    
    init(scan: SavedTwinScan, existingProjects: [String], onSave: @escaping (String, String) -> Void) {
        self.scan = scan
        self.existingProjects = existingProjects
        self._scanName = State(initialValue: scan.name)
        self._selectedProject = State(initialValue: scan.projectName)
        self.onSave = onSave
    }
    
    var body: some View {
        NavigationView {
            Form {
                Section(header: Text("Scan Name")) {
                    TextField("Scan Name", text: $scanName)
                }
                Section(header: Text("Project Folder")) {
                    Toggle("Create New Project", isOn: $isCreatingNewProject)
                    if isCreatingNewProject {
                        TextField("New Project Name", text: $newProjectName)
                            .textInputAutocapitalization(.words)
                    } else if !existingProjects.isEmpty {
                        Picker("Move to Project", selection: $selectedProject) {
                            ForEach(existingProjects, id: \.self) { proj in
                                Text(proj).tag(proj)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Rename / Move Scan")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        let cleanScan = TwinCaptureController.sanitizeName(scanName, fallback: scan.name)
                        let rawProj = isCreatingNewProject ? newProjectName : selectedProject
                        let cleanProj = TwinCaptureController.sanitizeName(rawProj, fallback: scan.projectName)
                        onSave(cleanScan, cleanProj)
                        dismiss()
                    }
                }
            }
        }
    }
}

// MARK: - 5. Saved Digital Twins List & 3D Viewer
struct SavedTwinsSheet: View {
    @ObservedObject var controller: TwinCaptureController
    var onExportZIP: (SavedTwinScan) -> Void
    var onExportBulkZIP: ([SavedTwinScan], String) -> Void
    var onContinueScan: (SavedTwinScan) -> Void
    var onExportDXF: (SavedTwinScan) -> Void
    var onExportSolidDXF: (SavedTwinScan) -> Void
    @Environment(\.dismiss) private var dismiss
    
    @State private var scanToEdit: SavedTwinScan? = nil
    @State private var searchText: String = ""
    @State private var selectedProjectFilter: String = "All Projects"
    @State private var showImportPicker: Bool = false
    @State private var importAlertMessage: String? = nil
    @State private var showImportAlert: Bool = false
    @State private var showNewProjectAlert: Bool = false
    @State private var newProjectInput: String = "" 
    
    private var filterOptions: [String] {
        ["All Projects"] + controller.allProjectNames
    }
    
    private var filteredScans: [SavedTwinScan] {
        controller.savedScans.filter { scan in
            let matchesProject = (selectedProjectFilter == "All Projects") || (scan.projectName == selectedProjectFilter)
            let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let matchesSearch = q.isEmpty
                || scan.name.lowercased().contains(q)
                || scan.projectName.lowercased().contains(q)
                || scan.pins.contains(where: { $0.title.lowercased().contains(q) || $0.note.lowercased().contains(q) })
            return matchesProject && matchesSearch
        }
    }
    
    private var visibleProjects: [String] {
        let names = Set(filteredScans.map { $0.projectName })
        return names.sorted()
    }
    
    var body: some View {
        NavigationView {
            List {
                // Project Filter & Bulk Archive Controls
                Section {
                    HStack {
                        Picker("Project Folder", selection: $selectedProjectFilter) {
                            ForEach(filterOptions, id: \.self) { option in
                                Text(option).tag(option)
                            }
                        }
                        .pickerStyle(.menu)
                        Spacer()
                        Button {
                            newProjectInput = ""
                            showNewProjectAlert = true
                        } label: {
                            Label("New Project", systemImage: "folder.badge.plus")
                                .font(.caption.bold())
                        }
                        .buttonStyle(.bordered)
                        .tint(.green)
                    }
                    
                    HStack(spacing: 10) {
                        Button {
                            showImportPicker = true
                        } label: {
                            Label("Import .ZIP", systemImage: "square.and.arrow.down.fill")
                                .font(.caption.bold())
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.blue)
                        
                        Button {
                            let label = selectedProjectFilter == "All Projects"
                                ? "All_Twins_Archive"
                                : selectedProjectFilter.replacingOccurrences(of: " ", with: "_") + "_Archive"
                            onExportBulkZIP(filteredScans, label)
                        } label: {
                            Label("Bulk Export (\(filteredScans.count))", systemImage: "archivebox.fill")
                                .font(.caption.bold())
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.orange)
                        .disabled(filteredScans.isEmpty)
                    }
                    .padding(.vertical, 2)
                }
                
                if filteredScans.isEmpty {
                    Text(controller.savedScans.isEmpty
                         ? "No saved digital twins yet. Tap 'Start LiDAR Digital Twin Capture' to begin, or tap 'Import .ZIP' to restore an archived scan."
                         : "No scans match your search or project filter.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                } else {
                    ForEach(visibleProjects, id: \.self) { project in
                        let projectScans = filteredScans.filter { $0.projectName == project }
                        if !projectScans.isEmpty {
                            Section(header:
                                HStack {
                                    Label(project, systemImage: "folder.fill")
                                    Spacer()
                                    Button {
                                        let archiveName = project.replacingOccurrences(of: " ", with: "_") + "_Project"
                                        onExportBulkZIP(projectScans, archiveName)
                                    } label: {
                                        Label("Zip Folder", systemImage: "square.and.arrow.up")
                                            .font(.caption2.bold())
                                    }
                                    .textCase(.none)
                                }
                            ) {
                                ForEach(projectScans) { scan in
                                    VStack(alignment: .leading, spacing: 6) {
                                        HStack {
                                            Text(scan.name)
                                                .font(.headline)
                                            Spacer()
                                            Button {
                                                scanToEdit = scan
                                            } label: {
                                                Label("Edit", systemImage: "pencil")
                                                    .font(.caption.bold())
                                            }
                                            .buttonStyle(.bordered)
                                            .tint(.blue)
                                            
                                            Text(scan.timestamp.formatted(date: .abbreviated, time: .shortened))
                                                .font(.caption2)
                                                .foregroundColor(.secondary)
                                        }
                                        Text("Mesh: \(scan.vertexCount) verts / \(scan.faceCount) faces • \(scan.pins.count) pins • \(scan.measurements.count) dims • \(scan.photos.count) photos")
                                            .font(.caption)
                                            .foregroundColor(.secondary)
                                        
                                        ScrollView(.horizontal, showsIndicators: false) {
                                            HStack(spacing: 8) {
                                                NavigationLink(destination: Twin3DInspectorView(scan: scan)) {
                                                    Text("Inspect 3D")
                                                        .font(.caption.bold())
                                                        .padding(.horizontal, 10)
                                                        .padding(.vertical, 6)
                                                        .background(Color.purple)
                                                        .foregroundColor(.white)
                                                        .cornerRadius(8)
                                                }
                                                .buttonStyle(.plain)
                                                
                                                Button("Continue Scan") {
                                                    onContinueScan(scan)
                                                }
                                                .buttonStyle(.borderedProminent)
                                                .tint(.green)
                                                .font(.caption.bold())
                                                
                                                Button("Export .DXF") {
                                                    onExportDXF(scan)
                                                }
                                                .buttonStyle(.borderedProminent)
                                                .tint(.teal)
                                                .font(.caption.bold())
                                                
                                                Button("Solid .DXF") {
                                                    onExportSolidDXF(scan)
                                                }
                                                .buttonStyle(.borderedProminent)
                                                .tint(.indigo)
                                                .font(.caption.bold())
                                                
                                                Button("Export .ZIP") {
                                                    onExportZIP(scan)
                                                }
                                                .buttonStyle(.borderedProminent)
                                                .tint(.orange)
                                                .font(.caption.bold())
                                            }
                                        }
                                        .padding(.top, 2)
                                    }
                                    .padding(.vertical, 4)
                                }
                                .onDelete { offsets in
                                    let idsToDelete = offsets.map { projectScans[$0].id }
                                    controller.deleteScans(withIDs: idsToDelete)
                                }
                            }
                        }
                    }
                }
            }
            .searchable(text: $searchText, prompt: "Search scans, projects, or pins")
            .navigationTitle("Saved Digital Twins")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .sheet(item: $scanToEdit) { scan in
                EditScanSheet(
                    scan: scan,
                    existingProjects: controller.allProjectNames
                ) { newName, newProject in
                    controller.renameAndMoveScan(scan, newName: newName, newProject: newProject)
                }
            }
            .fileImporter(
                isPresented: $showImportPicker,
                allowedContentTypes: [.zip],
                allowsMultipleSelection: false
            ) { result in
                switch result {
                case .success(let urls):
                    guard let zipURL = urls.first else { return }
                    let count = controller.importTwinZipPackage(from: zipURL)
                    if count > 0 {
                        importAlertMessage = "Imported \(count) scan(s) into Saved Digital Twins."
                    } else {
                        importAlertMessage = "Could not import archive. Make sure it is a LiDARtoCAD .ZIP file containing a manifest.json."
                    }
                    showImportAlert = true
                case .failure(let error):
                    importAlertMessage = "Import failed: \(error.localizedDescription)"
                    showImportAlert = true
                }
            }
            .alert("ZIP Import", isPresented: $showImportAlert) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(importAlertMessage ?? "")
            }
            .alert("Create New Project", isPresented: $showNewProjectAlert) {
                TextField("Project Name", text: $newProjectInput)
                Button("Cancel", role: .cancel) {}
                Button("Create") {
                    let created = controller.createProject(name: newProjectInput)
                    selectedProjectFilter = created
                }
            } message: {
                Text("Enter a name for the new project folder.")
            }
        }
    }
}

struct Twin3DInspectorView: View {
    let scan: SavedTwinScan
    
    var body: some View {
        VStack(spacing: 0) {
            if let objURL = scan.objURL {
                SceneKitOBJViewer(url: objURL, pins: scan.pins, measurements: scan.measurements)
                    .edgesIgnoringSafeArea(.bottom)
            } else {
                VStack(spacing: 12) {
                    Image(systemName: "cube.transparent")
                        .font(.system(size: 48))
                        .foregroundColor(.secondary)
                    Text("No Mesh Found")
                        .font(.headline)
                        .foregroundColor(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            
            List {
                if !scan.pins.isEmpty {
                    Section(header: Text("Spatial Pins (\(scan.pins.count))")) {
                        ForEach(scan.pins) { pin in
                            HStack {
                                Image(systemName: pin.category.symbolName)
                                    .foregroundColor(pin.category.badgeColor)
                                VStack(alignment: .leading) {
                                    Text(pin.title).font(.subheadline.bold())
                                    if !pin.note.isEmpty {
                                        Text(pin.note).font(.caption).foregroundColor(.secondary)
                                    }
                                }
                            }
                        }
                    }
                }
                if !scan.measurements.isEmpty {
                    Section(header: Text("Measurements (\(scan.measurements.count))")) {
                        ForEach(scan.measurements) { dim in
                            HStack {
                                Text(dim.label).font(.subheadline)
                                Spacer()
                                Text(dim.distanceFeetInches).font(.subheadline.monospacedDigit().bold())
                            }
                        }
                    }
                }
            }
            .frame(maxHeight: 240)
        }
        .navigationTitle(scan.name)
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - 6. Core ARKit / LiDAR Capture Controller
class TwinCaptureController: NSObject, ObservableObject, ARSessionDelegate, CLLocationManagerDelegate {
    @Published var savedScans: [SavedTwinScan] = []
    @Published var currentPins: [SpatialPin] = []
    @Published var currentMeasurements: [TwinMeasurement] = []
    @Published var currentPhotos: [TwinPhoto] = []
    @Published var isScanning = false
    @Published var isPaused = false
    @Published var toolMode: CaptureToolMode = .scan
    @Published var activeScanName = "Twin_01"
    @Published var activeProjectName = "Default Project"
    
    @Published var customProjects: [String] = []
    
    var allProjectNames: [String] {
        var names = Set(savedScans.map { $0.projectName })
        names.formUnion(customProjects)
        names.insert("Default Project")
        if !activeProjectName.isEmpty { names.insert(activeProjectName) }
        return names.sorted()
    }
    
    @discardableResult
    func createProject(name: String) -> String {
        let clean = Self.sanitizeName(name, fallback: "New Project")
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        let projDir = docs.appendingPathComponent("Twins/\(clean)", isDirectory: true)
        try? FileManager.default.createDirectory(at: projDir, withIntermediateDirectories: true)
        if !customProjects.contains(clean) {
            customProjects.append(clean)
        }
        activeProjectName = clean
        statusMessage = "Created project: \(clean)"
        return clean
    }
    
    func suggestedNextScanName() -> String {
        String(format: "Twin_%02d", savedScans.count + 1)
    }
    
    static func sanitizeName(_ raw: String, fallback: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return fallback }
        let forbidden = CharacterSet(charactersIn: "/\\:*?\"<>|")
        let cleaned = trimmed.components(separatedBy: forbidden).joined(separator: "_")
        return cleaned.isEmpty ? fallback : cleaned
    }
    @Published var statusMessage = "Ready to capture LiDAR digital twin"
    @Published var liveVertexCount = 0
    @Published var pendingMeasureStart: SIMD3<Float>? = nil
    
    let arView = ARView(frame: .zero)
    private let locationManager = CLLocationManager()
    private var lastLocation: CLLocation?
    private var activeScanDir: URL?
    private var continuingScanID: UUID?
    private var baseOBJText: String? = nil
    private var baseVertexCount: Int = 0
    private var baseFaceCount: Int = 0
    
    override init() {
        super.init()
        arView.session.delegate = self
        arView.automaticallyConfigureSession = false
        arView.environment.sceneUnderstanding.options = [.occlusion, .receivesLighting]
        
        locationManager.delegate = self
        locationManager.requestWhenInUseAuthorization()
        locationManager.startUpdatingLocation()
        
        loadSavedScansFromDisk()
    }
    
    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        lastLocation = locations.last
    }
    
    func startNewScan(name: String? = nil, projectName: String? = nil) {
        guard ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh) else {
            statusMessage = "LiDAR scanner is required on this device."
            return
        }
        continuingScanID = nil
        baseOBJText = nil
        baseVertexCount = 0
        baseFaceCount = 0
        activeScanName = Self.sanitizeName(name ?? suggestedNextScanName(), fallback: suggestedNextScanName())
        activeProjectName = Self.sanitizeName(projectName ?? activeProjectName, fallback: "Default Project")
        activeScanDir = makeScanDirectory(for: activeScanName, projectName: activeProjectName)
        
        currentPins.removeAll()
        currentMeasurements.removeAll()
        currentPhotos.removeAll()
        pendingMeasureStart = nil
        
        let config = ARWorldTrackingConfiguration()
        if ARWorldTrackingConfiguration.supportsSceneReconstruction(.meshWithClassification) {
            config.sceneReconstruction = .meshWithClassification
        } else if ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh) {
            config.sceneReconstruction = .mesh
        }
        config.planeDetection = [.horizontal, .vertical]
        config.environmentTexturing = .automatic
        arView.session.run(config, options: [.resetTracking, .removeExistingAnchors])
        
        isScanning = true
        isPaused = false
        toolMode = .scan
        statusMessage = "Scanning... Walk slowly to build mesh."
    }
    
    /// Twindo-style relocalization: loads the saved ARWorldMap so scanning continues in the same coordinate space
    func continueExistingScan(_ scan: SavedTwinScan) {
        guard ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh) else {
            statusMessage = "LiDAR scanner is required on this device."
            return
        }
        continuingScanID = scan.id
        activeScanName = scan.name
        activeProjectName = scan.projectName
        activeScanDir = scan.directoryURL
        currentPins = scan.pins
        currentMeasurements = scan.measurements
        currentPhotos = scan.photos
        pendingMeasureStart = nil
        
        // Preserve previously captured mesh geometry so new ARMeshAnchors append instead of overwriting
        if let objURL = scan.objURL,
           let existingOBJ = try? String(contentsOf: objURL, encoding: .utf8) {
            baseOBJText = existingOBJ
            baseVertexCount = scan.vertexCount
            baseFaceCount = scan.faceCount
            liveVertexCount = scan.vertexCount
        } else {
            baseOBJText = nil
            baseVertexCount = 0
            baseFaceCount = 0
            liveVertexCount = 0
        }
        
        let config = ARWorldTrackingConfiguration()
        if ARWorldTrackingConfiguration.supportsSceneReconstruction(.meshWithClassification) {
            config.sceneReconstruction = .meshWithClassification
        } else if ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh) {
            config.sceneReconstruction = .mesh
        }
        config.planeDetection = [.horizontal, .vertical]
        config.environmentTexturing = .automatic
        
        if let mapURL = scan.worldMapURL,
           let mapData = try? Data(contentsOf: mapURL),
           let worldMap = try? NSKeyedUnarchiver.unarchivedObject(ofClass: ARWorldMap.self, from: mapData) {
            config.initialWorldMap = worldMap
            statusMessage = "Relocalizing \(scan.name)... Point at a previously scanned wall."
        } else {
            statusMessage = "Continuing \(scan.name) (no saved world map found)."
        }
        
        arView.session.run(config, options: [])
        isScanning = true
        isPaused = false
        toolMode = .scan
    }
    
    func togglePause() {
        if isPaused {
            if let cfg = arView.session.configuration {
                arView.session.run(cfg, options: [])
            }
            isPaused = false
            statusMessage = "Scan resumed."
        } else {
            arView.session.pause()
            isPaused = true
            statusMessage = "Scan paused."
        }
    }
    
    func handleScreenTap(at point: CGPoint, onRequestPinComposer: (SIMD3<Float>) -> Void) {
        guard isScanning, !isPaused else { return }
        guard let result = arView.raycast(from: point, allowing: .estimatedPlane, alignment: .any).first else {
            statusMessage = "No surface hit — aim at a scanned surface."
            return
        }
        let col = result.worldTransform.columns.3
        let hitPos = SIMD3<Float>(col.x, col.y, col.z)
        
        switch toolMode {
        case .scan:
            break
        case .pin:
            onRequestPinComposer(hitPos)
        case .measure:
            if let start = pendingMeasureStart {
                let dim = TwinMeasurement(
                    label: "Dim \(currentMeasurements.count + 1)",
                    startX: start.x, startY: start.y, startZ: start.z,
                    endX: hitPos.x, endY: hitPos.y, endZ: hitPos.z
                )
                currentMeasurements.append(dim)
                pendingMeasureStart = nil
                statusMessage = "Measured: \(dim.distanceFeetInches)"
            } else {
                pendingMeasureStart = hitPos
                statusMessage = "Tap second point to finish measurement."
            }
        case .photo:
            captureSpatialPhoto()
        }
    }
    
    func addPin(title: String, note: String, category: TwinPinCategory, at pos: SIMD3<Float>) {
        let pin = SpatialPin(title: title, note: note, category: category, posX: pos.x, posY: pos.y, posZ: pos.z)
        currentPins.append(pin)
        statusMessage = "Pinned: \(title)"
    }
    
    func captureSpatialPhoto() {
        guard let frame = arView.session.currentFrame, let dir = activeScanDir else { return }
        let ciImage = CIImage(cvPixelBuffer: frame.capturedImage).oriented(.right)
        let context = CIContext()
        guard let cgImage = context.createCGImage(ciImage, from: ciImage.extent) else { return }
        let uiImage = UIImage(cgImage: cgImage)
        guard let jpegData = uiImage.jpegData(compressionQuality: 0.82) else { return }
        
        let filename = String(format: "photo_%03d.jpg", currentPhotos.count + 1)
        let photoURL = dir.appendingPathComponent(filename)
        try? jpegData.write(to: photoURL, options: .atomic)
        
        let t = frame.camera.transform.columns.3
        currentPhotos.append(TwinPhoto(filename: filename, posX: t.x, posY: t.y, posZ: t.z))
        statusMessage = "Saved spatial photo \(filename)"
    }
    
    func finishAndSaveCurrentScan() {
        guard let dir = activeScanDir else { return }
        statusMessage = "Exporting mesh & ARWorldMap..."
        
        let (objURL, vCount, fCount) = exportCurrentMeshOBJ(to: dir, baseName: activeScanName)
        let worldMapURL = dir.appendingPathComponent("\(activeScanName).arworldmap")
        
        arView.session.getCurrentWorldMap { [weak self] worldMap, _ in
            guard let self = self else { return }
            var mapSaved = false
            if let map = worldMap,
               let data = try? NSKeyedArchiver.archivedData(withRootObject: map, requiringSecureCoding: true) {
                try? data.write(to: worldMapURL, options: .atomic)
                mapSaved = true
            }
            
            let manifest = TwinCaptureManifest(
                projectName: self.activeProjectName,
                scanName: self.activeScanName,
                capturedAt: Date(),
                latitude: self.lastLocation?.coordinate.latitude,
                longitude: self.lastLocation?.coordinate.longitude,
                meshVertexCount: vCount,
                meshFaceCount: fCount,
                pins: self.currentPins,
                measurements: self.currentMeasurements,
                photos: self.currentPhotos,
                worldMapIncluded: mapSaved
            )
            
            let manifestURL = dir.appendingPathComponent("manifest.json")
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            if let mData = try? encoder.encode(manifest) {
                try? mData.write(to: manifestURL, options: .atomic)
            }
            
            DispatchQueue.main.async {
                self.arView.session.pause()
                self.isScanning = false
                self.isPaused = false
                
                let saved = SavedTwinScan(
                    id: self.continuingScanID ?? UUID(),
                    name: self.activeScanName,
                    projectName: self.activeProjectName,
                    timestamp: Date(),
                    directoryURL: dir,
                    objURL: objURL,
                    worldMapURL: mapSaved ? worldMapURL : nil,
                    pins: self.currentPins,
                    measurements: self.currentMeasurements,
                    photos: self.currentPhotos,
                    vertexCount: vCount,
                    faceCount: fCount
                )
                
                if let idx = self.savedScans.firstIndex(where: { $0.id == saved.id }) {
                    self.savedScans[idx] = saved
                } else {
                    self.savedScans.insert(saved, at: 0)
                }
                self.continuingScanID = nil
                self.baseOBJText = nil
                self.baseVertexCount = 0
                self.baseFaceCount = 0
                self.statusMessage = "Saved \(saved.name) (\(vCount) verts, \(saved.pins.count) pins)"
            }
        }
    }
    
    func session(_ session: ARSession, didUpdate anchors: [ARAnchor]) {
        guard isScanning, let frame = session.currentFrame else { return }
        let newVerts = frame.anchors.compactMap { $0 as? ARMeshAnchor }.reduce(0) { $0 + $1.geometry.vertices.count }
        let combined = self.baseVertexCount + newVerts
        DispatchQueue.main.async {
            self.liveVertexCount = combined
        }
    }
    
    private func makeScanDirectory(for name: String, projectName: String) -> URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        let dir = docs.appendingPathComponent("Twins/\(projectName)/\(name)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
    
    private func loadSavedScansFromDisk() {
        let fm = FileManager.default
        let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first!
        let twinsRoot = docs.appendingPathComponent("Twins", isDirectory: true)
        guard let topEntries = try? fm.contentsOfDirectory(at: twinsRoot, includingPropertiesForKeys: nil) else { return }
        
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        
        var candidateDirs: [URL] = []
        for entry in topEntries where entry.hasDirectoryPath {
            let directManifest = entry.appendingPathComponent("manifest.json")
            if fm.fileExists(atPath: directManifest.path) {
                candidateDirs.append(entry) // legacy Twins/<Scan>
            } else {
                let projName = entry.lastPathComponent
                if !self.customProjects.contains(projName) {
                    self.customProjects.append(projName)
                }
                if let nested = try? fm.contentsOfDirectory(at: entry, includingPropertiesForKeys: nil) {
                    for sub in nested where sub.hasDirectoryPath {
                        if fm.fileExists(atPath: sub.appendingPathComponent("manifest.json").path) {
                            candidateDirs.append(sub) // Twins/<Project>/<Scan>
                        }
                    }
                }
            }
        }
        
        var loaded: [SavedTwinScan] = []
        for dir in candidateDirs {
            let manifestURL = dir.appendingPathComponent("manifest.json")
            guard let data = try? Data(contentsOf: manifestURL),
                  let manifest = try? decoder.decode(TwinCaptureManifest.self, from: data) else { continue }
            
            let objURL = dir.appendingPathComponent("\(manifest.scanName).obj")
            let mapURL = dir.appendingPathComponent("\(manifest.scanName).arworldmap")
            loaded.append(SavedTwinScan(
                id: UUID(),
                name: manifest.scanName,
                projectName: manifest.projectName,
                timestamp: manifest.capturedAt,
                directoryURL: dir,
                objURL: fm.fileExists(atPath: objURL.path) ? objURL : nil,
                worldMapURL: fm.fileExists(atPath: mapURL.path) ? mapURL : nil,
                pins: manifest.pins,
                measurements: manifest.measurements,
                photos: manifest.photos,
                vertexCount: manifest.meshVertexCount,
                faceCount: manifest.meshFaceCount
            ))
        }
        self.savedScans = loaded.sorted { $0.timestamp > $1.timestamp }
    }
    
    func renameAndMoveScan(_ scan: SavedTwinScan, newName: String, newProject: String) {
        let cleanName = Self.sanitizeName(newName, fallback: scan.name)
        let cleanProject = Self.sanitizeName(newProject, fallback: scan.projectName)
        let fm = FileManager.default
        let targetDir = makeScanDirectory(for: cleanName, projectName: cleanProject)
        
        var finalDir = scan.directoryURL
        if targetDir.standardizedFileURL != scan.directoryURL.standardizedFileURL {
            // If target folder already exists and is empty (just created), remove before moving
            if fm.fileExists(atPath: targetDir.path) {
                try? fm.removeItem(at: targetDir)
            }
            let parent = targetDir.deletingLastPathComponent()
            try? fm.createDirectory(at: parent, withIntermediateDirectories: true)
            do {
                try fm.moveItem(at: scan.directoryURL, to: targetDir)
                finalDir = targetDir
            } catch {
                statusMessage = "Move failed: \(error.localizedDescription)"
                return
            }
        }
        
        // Rename .obj and .arworldmap files if scan name changed
        var finalObjURL = scan.objURL.map { finalDir.appendingPathComponent($0.lastPathComponent) }
        var finalMapURL = scan.worldMapURL.map { finalDir.appendingPathComponent($0.lastPathComponent) }
        
        if cleanName != scan.name {
            if let oldObj = finalObjURL, fm.fileExists(atPath: oldObj.path) {
                let newObj = finalDir.appendingPathComponent("\(cleanName).obj")
                try? fm.moveItem(at: oldObj, to: newObj)
                finalObjURL = newObj
            }
            if let oldMap = finalMapURL, fm.fileExists(atPath: oldMap.path) {
                let newMap = finalDir.appendingPathComponent("\(cleanName).arworldmap")
                try? fm.moveItem(at: oldMap, to: newMap)
                finalMapURL = newMap
            }
        }
        
        // Update manifest.json with the new scanName & projectName
        let manifestURL = finalDir.appendingPathComponent("manifest.json")
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let data = try? Data(contentsOf: manifestURL),
           var manifest = try? decoder.decode(TwinCaptureManifest.self, from: data) {
            manifest.scanName = cleanName
            manifest.projectName = cleanProject
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            if let updated = try? encoder.encode(manifest) {
                try? updated.write(to: manifestURL, options: .atomic)
            }
        }
        
        if let idx = savedScans.firstIndex(where: { $0.id == scan.id }) {
            savedScans[idx].name = cleanName
            savedScans[idx].projectName = cleanProject
            savedScans[idx].directoryURL = finalDir
            savedScans[idx].objURL = finalObjURL
            savedScans[idx].worldMapURL = finalMapURL
        }
        statusMessage = "Updated: \(cleanProject) / \(cleanName)"
    }
    
    func deleteScans(withIDs ids: [UUID]) {
        let fm = FileManager.default
        for id in ids {
            if let idx = savedScans.firstIndex(where: { $0.id == id }) {
                try? fm.removeItem(at: savedScans[idx].directoryURL)
                savedScans.remove(at: idx)
            }
        }
    }
    
    func deleteScans(at offsets: IndexSet) {
        let fm = FileManager.default
        for idx in offsets {
            try? fm.removeItem(at: savedScans[idx].directoryURL)
        }
        savedScans.remove(atOffsets: offsets)
    }
    
    private func exportCurrentMeshOBJ(to dir: URL, baseName: String) -> (URL?, Int, Int) {
        let outURL = dir.appendingPathComponent("\(baseName).obj")
        guard let frame = arView.session.currentFrame else {
            if let existing = baseOBJText {
                try? existing.write(to: outURL, atomically: true, encoding: .utf8)
                return (outURL, baseVertexCount, baseFaceCount)
            }
            return (nil, 0, 0)
        }
        let meshAnchors = frame.anchors.compactMap { $0 as? ARMeshAnchor }
        
        // Start from the existing .OBJ mesh when continuing a scan so old points are retained
        var obj: String
        var vOffset: Int
        var totalVerts: Int
        var totalFaces: Int
        
        if let existing = baseOBJText, !existing.isEmpty {
            obj = existing.hasSuffix("\n") ? existing : existing + "\n"
            obj += "# --- Continued Scan Appended ---\n"
            vOffset = baseVertexCount + 1
            totalVerts = baseVertexCount
            totalFaces = baseFaceCount
        } else {
            obj = "# LiDARtoCAD LiDAR Mesh (Meters, Y-Up)\no \(baseName)\n"
            vOffset = 1
            totalVerts = 0
            totalFaces = 0
        }
        
        guard !meshAnchors.isEmpty else {
            if baseOBJText != nil {
                try? obj.write(to: outURL, atomically: true, encoding: .utf8)
                return (outURL, totalVerts, totalFaces)
            }
            return (nil, 0, 0)
        }
        
        for anchor in meshAnchors {
            let geom = anchor.geometry
            let vertices = geom.vertices
            let faces = geom.faces
            let t = anchor.transform
            
            for i in 0..<vertices.count {
                let ptr = vertices.buffer.contents().advanced(by: vertices.offset + vertices.stride * i)
                let local = ptr.assumingMemoryBound(to: SIMD3<Float>.self).pointee
                let world = t * SIMD4<Float>(local.x, local.y, local.z, 1.0)
                obj += String(format: "v %.4f %.4f %.4f\n", world.x, world.y, world.z)
            }
            
            let idxSize = faces.bytesPerIndex
            let idxPerFace = faces.indexCountPerPrimitive
            for i in 0..<faces.count {
                let fPtr = faces.buffer.contents().advanced(by: i * idxPerFace * idxSize)
                var idxs: [Int] = []
                for j in 0..<idxPerFace {
                    let ePtr = fPtr.advanced(by: j * idxSize)
                    let raw = idxSize == 4
                        ? Int(ePtr.assumingMemoryBound(to: UInt32.self).pointee)
                        : Int(ePtr.assumingMemoryBound(to: UInt16.self).pointee)
                    idxs.append(raw + vOffset)
                }
                if idxs.count == 3 {
                    obj += "f \(idxs[0]) \(idxs[1]) \(idxs[2])\n"
                    totalFaces += 1
                }
            }
            vOffset += vertices.count
            totalVerts += vertices.count
        }
        
        try? obj.write(to: outURL, atomically: true, encoding: .utf8)
        return (outURL, totalVerts, totalFaces)
    }
    

    /// Exports a standalone 3D ASCII DXF file (AutoCAD R12 compatible) containing:
    /// - Layer "MESH": 3DFACE triangles converted from the scan's .OBJ mesh
    /// - Layer "PINS": POINT markers + TEXT labels for each spatial pin
    /// - Layer "MEASUREMENTS": 3D LINE segments + TEXT distance labels
    func exportTwinDXF(for scan: SavedTwinScan) -> URL? {
        var dxf = """
        0
        SECTION
        2
        HEADER
        9
        $ACADVER
        1
        AC1009
        9
        $INSUNITS
        70
        6
        0
        ENDSEC
        0
        SECTION
        2
        TABLES
        0
        TABLE
        2
        LAYER
        70
        3
        0
        LAYER
        2
        MESH
        70
        0
        62
        8
        6
        CONTINUOUS
        0
        LAYER
        2
        PINS
        70
        0
        62
        1
        6
        CONTINUOUS
        0
        LAYER
        2
        MEASUREMENTS
        70
        0
        62
        4
        6
        CONTINUOUS
        0
        ENDTAB
        0
        ENDSEC
        0
        SECTION
        2
        ENTITIES
        
        """
        
        // 1. Convert OBJ mesh vertices & faces -> DXF 3DFACE entities
        // Note: ARKit/OBJ uses Y-up; CAD/DXF uses Z-up (mapped as x->X, -z->Y, y->Z)
        if let objURL = scan.objURL,
           let objText = try? String(contentsOf: objURL, encoding: .utf8) {
            var vertices: [SIMD3<Float>] = []
            for rawLine in objText.split(whereSeparator: \.isNewline) {
                let line = rawLine.trimmingCharacters(in: .whitespaces)
                if line.hasPrefix("v ") {
                    let parts = line.split(separator: " ")
                    if parts.count >= 4,
                       let x = Float(parts[1]),
                       let y = Float(parts[2]),
                       let z = Float(parts[3]) {
                        vertices.append(SIMD3<Float>(x, y, z))
                    }
                } else if line.hasPrefix("f ") {
                    let parts = line.split(separator: " ")
                    if parts.count >= 4 {
                        let i0 = Int(parts[1].split(separator: "/").first ?? "") ?? 0
                        let i1 = Int(parts[2].split(separator: "/").first ?? "") ?? 0
                        let i2 = Int(parts[3].split(separator: "/").first ?? "") ?? 0
                        if i0 > 0, i1 > 0, i2 > 0,
                           i0 <= vertices.count, i1 <= vertices.count, i2 <= vertices.count {
                            let v0 = vertices[i0 - 1]
                            let v1 = vertices[i1 - 1]
                            let v2 = vertices[i2 - 1]
                            dxf += Self.dxf3DFace(layer: "MESH", v0: v0, v1: v1, v2: v2)
                        }
                    }
                }
            }
        }
        
        // 2. Spatial Pins -> POINT + TEXT on layer "PINS"
        for pin in scan.pins {
            let p = Self.toCAD(pin.position)
            dxf += String(format: "0\nPOINT\n8\nPINS\n10\n%.4f\n20\n%.4f\n30\n%.4f\n", p.x, p.y, p.z)
            let safeTitle = pin.title.replacingOccurrences(of: "\n", with: " ")
            dxf += String(format: "0\nTEXT\n8\nPINS\n10\n%.4f\n20\n%.4f\n30\n%.4f\n40\n0.12\n1\n[%@] %@\n",
                          p.x + 0.05, p.y + 0.05, p.z, pin.category.rawValue, safeTitle)
        }
        
        // 3. Measurements -> 3D LINE + midpoint TEXT on layer "MEASUREMENTS"
        for dim in scan.measurements {
            let a = Self.toCAD(SIMD3<Float>(dim.startX, dim.startY, dim.startZ))
            let b = Self.toCAD(SIMD3<Float>(dim.endX, dim.endY, dim.endZ))
            let mid = (a + b) * 0.5
            dxf += String(format: "0\nLINE\n8\nMEASUREMENTS\n10\n%.4f\n20\n%.4f\n30\n%.4f\n11\n%.4f\n21\n%.4f\n31\n%.4f\n",
                          a.x, a.y, a.z, b.x, b.y, b.z)
            dxf += String(format: "0\nTEXT\n8\nMEASUREMENTS\n10\n%.4f\n20\n%.4f\n30\n%.4f\n40\n0.12\n1\n%@: %@\n",
                          mid.x, mid.y, mid.z + 0.05, dim.label, dim.distanceFeetInches)
        }
        
        dxf += "0\nENDSEC\n0\nEOF\n"
        
        let safeName = scan.name.replacingOccurrences(of: " ", with: "_")
        let outURL = FileManager.default.temporaryDirectory.appendingPathComponent("\(safeName)_3D.dxf")
        do {
            try dxf.write(to: outURL, atomically: true, encoding: .utf8)
            statusMessage = "Exported \(safeName)_3D.dxf"
            return outURL
        } catch {
            statusMessage = "DXF export failed: \(error.localizedDescription)"
            return nil
        }
    }
    
    /// Converts ARKit/OBJ right-handed Y-up coordinates to CAD right-handed Z-up (x -> X, -z -> Y, y -> Z)
    private static func toCAD(_ v: SIMD3<Float>) -> SIMD3<Float> {
        SIMD3<Float>(v.x, -v.z, v.y)
    }
    
    private static func dxf3DFace(layer: String, v0: SIMD3<Float>, v1: SIMD3<Float>, v2: SIMD3<Float>) -> String {
        let a = toCAD(v0)
        let b = toCAD(v1)
        let c = toCAD(v2)
        // AutoCAD 3DFACE requires 4 corners; repeat the 3rd vertex for triangles
        return String(
            format: "0\n3DFACE\n8\n%@\n10\n%.4f\n20\n%.4f\n30\n%.4f\n11\n%.4f\n21\n%.4f\n31\n%.4f\n12\n%.4f\n22\n%.4f\n32\n%.4f\n13\n%.4f\n23\n%.4f\n33\n%.4f\n",
            layer,
            a.x, a.y, a.z,
            b.x, b.y, b.z,
            c.x, c.y, c.z,
            c.x, c.y, c.z
        )
    }


    /// Converts the scan's .OBJ triangle mesh into closed, watertight solid triangular prisms (wedges)
    /// and exports them as an AutoCAD-compatible ASCII DXF ("SOLID_MESH" layer).
    /// Also saves a companion watertight "_solid.obj" in the scan's directory for downstream CAD/STL tools.
    func exportTwinSolidDXF(for scan: SavedTwinScan, shellThickness: Float = 0.05) -> URL? {
        guard let objURL = scan.objURL,
              let objText = try? String(contentsOf: objURL, encoding: .utf8) else {
            statusMessage = "No mesh found to convert to solid."
            return nil
        }
        
        // 1. Parse vertices & triangle faces from the OBJ mesh
        var vertices: [SIMD3<Float>] = []
        var triangles: [(Int, Int, Int)] = []
        
        for rawLine in objText.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("v ") {
                let parts = line.split(separator: " ")
                if parts.count >= 4,
                   let x = Float(parts[1]),
                   let y = Float(parts[2]),
                   let z = Float(parts[3]) {
                    vertices.append(SIMD3<Float>(x, y, z))
                }
            } else if line.hasPrefix("f ") {
                let parts = line.split(separator: " ")
                if parts.count >= 4 {
                    let i0 = Int(parts[1].split(separator: "/").first ?? "") ?? 0
                    let i1 = Int(parts[2].split(separator: "/").first ?? "") ?? 0
                    let i2 = Int(parts[3].split(separator: "/").first ?? "") ?? 0
                    if i0 > 0, i1 > 0, i2 > 0,
                       i0 <= vertices.count, i1 <= vertices.count, i2 <= vertices.count {
                        triangles.append((i0 - 1, i1 - 1, i2 - 1))
                    }
                }
            }
        }
        
        guard !vertices.isEmpty, !triangles.isEmpty else {
            statusMessage = "Mesh is empty — nothing to solidify."
            return nil
        }
        
        // 2. Build DXF header with SOLID_MESH, PINS, and MEASUREMENTS layers
        var dxf = """
        0
        SECTION
        2
        HEADER
        9
        $ACADVER
        1
        AC1009
        9
        $INSUNITS
        70
        6
        0
        ENDSEC
        0
        SECTION
        2
        TABLES
        0
        TABLE
        2
        LAYER
        70
        3
        0
        LAYER
        2
        SOLID_MESH
        70
        0
        62
        3
        6
        CONTINUOUS
        0
        LAYER
        2
        PINS
        70
        0
        62
        1
        6
        CONTINUOUS
        0
        LAYER
        2
        MEASUREMENTS
        70
        0
        62
        4
        6
        CONTINUOUS
        0
        ENDTAB
        0
        ENDSEC
        0
        SECTION
        2
        ENTITIES
        
        """
        
        // Also build a watertight solid .OBJ companion file
        var solidOBJ = "# LiDARtoCAD Solidified Mesh (thickness: \(shellThickness) m)\no \(scan.name)_Solid\n"
        var objVIndex = 1
        
        // 3. Extrude each triangle along its unit normal to form a closed 6-vertex, 8-face solid prism
        for (i0, i1, i2) in triangles {
            let v0 = vertices[i0]
            let v1 = vertices[i1]
            let v2 = vertices[i2]
            
            let e1 = v1 - v0
            let e2 = v2 - v0
            let cross = simd_cross(e1, e2)
            let len = simd_length(cross)
            guard len > 1e-6 else { continue } // skip degenerate zero-area triangles
            let normal = cross / len
            let offset = -normal * shellThickness
            
            let b0 = v0 + offset
            let b1 = v1 + offset
            let b2 = v2 + offset
            
            // DXF 3DFACE entities forming a closed solid triangular prism:
            // Top face
            dxf += Self.dxf3DFace(layer: "SOLID_MESH", v0: v0, v1: v1, v2: v2)
            // Bottom face (reversed winding for outward normal)
            dxf += Self.dxf3DFace(layer: "SOLID_MESH", v0: b0, v1: b2, v2: b1)
            // 3 Side walls (each wall = 2 triangles)
            dxf += Self.dxf3DFace(layer: "SOLID_MESH", v0: v0, v1: b0, v2: b1)
            dxf += Self.dxf3DFace(layer: "SOLID_MESH", v0: v0, v1: b1, v2: v1)
            
            dxf += Self.dxf3DFace(layer: "SOLID_MESH", v0: v1, v1: b1, v2: b2)
            dxf += Self.dxf3DFace(layer: "SOLID_MESH", v0: v1, v1: b2, v2: v2)
            
            dxf += Self.dxf3DFace(layer: "SOLID_MESH", v0: v2, v1: b2, v2: b0)
            dxf += Self.dxf3DFace(layer: "SOLID_MESH", v0: v2, v1: b0, v2: v0)
            
            // Companion watertight OBJ
            solidOBJ += String(format: "v %.4f %.4f %.4f\nv %.4f %.4f %.4f\nv %.4f %.4f %.4f\n", v0.x, v0.y, v0.z, v1.x, v1.y, v1.z, v2.x, v2.y, v2.z)
            solidOBJ += String(format: "v %.4f %.4f %.4f\nv %.4f %.4f %.4f\nv %.4f %.4f %.4f\n", b0.x, b0.y, b0.z, b1.x, b1.y, b1.z, b2.x, b2.y, b2.z)
            let t0 = objVIndex, t1 = objVIndex + 1, t2 = objVIndex + 2
            let w0 = objVIndex + 3, w1 = objVIndex + 4, w2 = objVIndex + 5
            solidOBJ += "f \(t0) \(t1) \(t2)\n"
            solidOBJ += "f \(w0) \(w2) \(w1)\n"
            solidOBJ += "f \(t0) \(w0) \(w1)\nf \(t0) \(w1) \(t1)\n"
            solidOBJ += "f \(t1) \(w1) \(w2)\nf \(t1) \(w2) \(t2)\n"
            solidOBJ += "f \(t2) \(w2) \(w0)\nf \(t2) \(w0) \(t0)\n"
            objVIndex += 6
        }
        
        // 4. Spatial Pins -> POINT + TEXT
        for pin in scan.pins {
            let p = Self.toCAD(pin.position)
            dxf += String(format: "0\nPOINT\n8\nPINS\n10\n%.4f\n20\n%.4f\n30\n%.4f\n", p.x, p.y, p.z)
            let safeTitle = pin.title.replacingOccurrences(of: "\n", with: " ")
            dxf += String(format: "0\nTEXT\n8\nPINS\n10\n%.4f\n20\n%.4f\n30\n%.4f\n40\n0.12\n1\n[%@] %@\n",
                          p.x + 0.05, p.y + 0.05, p.z, pin.category.rawValue, safeTitle)
        }
        
        // 5. Measurements -> 3D LINE + midpoint TEXT
        for dim in scan.measurements {
            let a = Self.toCAD(SIMD3<Float>(dim.startX, dim.startY, dim.startZ))
            let b = Self.toCAD(SIMD3<Float>(dim.endX, dim.endY, dim.endZ))
            let mid = (a + b) * 0.5
            dxf += String(format: "0\nLINE\n8\nMEASUREMENTS\n10\n%.4f\n20\n%.4f\n30\n%.4f\n11\n%.4f\n21\n%.4f\n31\n%.4f\n",
                          a.x, a.y, a.z, b.x, b.y, b.z)
            dxf += String(format: "0\nTEXT\n8\nMEASUREMENTS\n10\n%.4f\n20\n%.4f\n30\n%.4f\n40\n0.12\n1\n%@: %@\n",
                          mid.x, mid.y, mid.z + 0.05, dim.label, dim.distanceFeetInches)
        }
        
        dxf += "0\nENDSEC\n0\nEOF\n"
        
        let safeName = scan.name.replacingOccurrences(of: " ", with: "_")
        let solidOBJURL = scan.directoryURL.appendingPathComponent("\(safeName)_solid.obj")
        try? solidOBJ.write(to: solidOBJURL, atomically: true, encoding: .utf8)
        
        let outURL = FileManager.default.temporaryDirectory.appendingPathComponent("\(safeName)_SOLID_3D.dxf")
        do {
            try dxf.write(to: outURL, atomically: true, encoding: .utf8)
            statusMessage = "Exported \(safeName)_SOLID_3D.dxf"
            return outURL
        } catch {
            statusMessage = "Solid DXF export failed: \(error.localizedDescription)"
            return nil
        }
    }

    /// Exports a Twindo-style debug/transfer .ZIP containing the mesh, manifest, world map, and spatial photos
    func exportTwinZipPackage(for scan: SavedTwinScan) -> URL? {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: scan.directoryURL, includingPropertiesForKeys: nil) else { return nil }
        var entries: [(name: String, data: Data)] = []
        for file in files {
            if let data = try? Data(contentsOf: file) {
                entries.append((name: file.lastPathComponent, data: data))
            }
        }
        guard !entries.isEmpty else { return nil }
        let zipData = Self.createZipArchive(entries: entries)
        let outURL = FileManager.default.temporaryDirectory.appendingPathComponent(scan.zipFilename)
        try? zipData.write(to: outURL, options: .atomic)
        return outURL
    }
    

    /// Exports multiple scans (a whole project folder or filtered selection) into a single .ZIP archive
    /// preserving the `<Project>/<Scan>/<file>` folder structure so it can be re-imported later.
    func exportBulkZipPackage(for scans: [SavedTwinScan], archiveName: String) -> URL? {
        let fm = FileManager.default
        var entries: [(name: String, data: Data)] = []
        for scan in scans {
            guard let files = try? fm.contentsOfDirectory(at: scan.directoryURL, includingPropertiesForKeys: nil) else { continue }
            let proj = Self.sanitizeName(scan.projectName, fallback: "Default Project")
            let name = Self.sanitizeName(scan.name, fallback: "Twin")
            for file in files where !file.hasDirectoryPath {
                if let data = try? Data(contentsOf: file) {
                    entries.append((name: "\(proj)/\(name)/\(file.lastPathComponent)", data: data))
                }
            }
        }
        guard !entries.isEmpty else {
            statusMessage = "No files found to archive."
            return nil
        }
        let zipData = Self.createZipArchive(entries: entries)
        let safeArchive = Self.sanitizeName(archiveName, fallback: "Twins_Archive").replacingOccurrences(of: " ", with: "_")
        let outURL = FileManager.default.temporaryDirectory.appendingPathComponent("\(safeArchive).zip")
        do {
            try zipData.write(to: outURL, options: .atomic)
            statusMessage = "Exported \(scans.count) scan(s) to \(safeArchive).zip"
            return outURL
        } catch {
            statusMessage = "Bulk export failed: \(error.localizedDescription)"
            return nil
        }
    }
    
    /// Imports a single-scan or bulk multi-scan .ZIP archive back into `Documents/Twins/`.
    /// Supports both uncompressed (STORE, method 0) and DEFLATE (method 8) ZIP entries.
    func importTwinZipPackage(from url: URL) -> Int {
        let didAccess = url.startAccessingSecurityScopedResource()
        defer { if didAccess { url.stopAccessingSecurityScopedResource() } }
        
        guard let zipData = try? Data(contentsOf: url) else {
            statusMessage = "Could not read ZIP file."
            return 0
        }
        let entries = Self.extractZipEntries(from: zipData)
        guard !entries.isEmpty else {
            statusMessage = "ZIP archive is empty or unsupported."
            return 0
        }
        
        let fm = FileManager.default
        let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first!
        let twinsRoot = docs.appendingPathComponent("Twins", isDirectory: true)
        
        // Check if this is a single-scan ZIP (manifest.json at root) vs bulk ZIP (<Project>/<Scan>/manifest.json)
        let hasRootManifest = entries.contains { $0.name == "manifest.json" }
        var importedManifestDirs: Set<URL> = []
        
        if hasRootManifest {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            var targetProject = "Imported"
            var targetScan = url.deletingPathExtension().lastPathComponent
            if let mEntry = entries.first(where: { $0.name == "manifest.json" }),
               let manifest = try? decoder.decode(TwinCaptureManifest.self, from: mEntry.data) {
                targetProject = Self.sanitizeName(manifest.projectName, fallback: "Imported")
                targetScan = Self.sanitizeName(manifest.scanName, fallback: targetScan)
            }
            let destDir = makeScanDirectory(for: targetScan, projectName: targetProject)
            for entry in entries where !entry.name.hasSuffix("/") {
                let filename = (entry.name as NSString).lastPathComponent
                guard !filename.isEmpty else { continue }
                try? entry.data.write(to: destDir.appendingPathComponent(filename), options: .atomic)
            }
            importedManifestDirs.insert(destDir)
        } else {
            for entry in entries where !entry.name.hasSuffix("/") {
                let cleanRel = entry.name.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                let parts = cleanRel.split(separator: "/").map(String.init)
                guard !parts.isEmpty, !parts.contains("..") else { continue }
                let destURL = parts.reduce(twinsRoot) { $0.appendingPathComponent($1) }
                let parent = destURL.deletingLastPathComponent()
                try? fm.createDirectory(at: parent, withIntermediateDirectories: true)
                try? entry.data.write(to: destURL, options: .atomic)
                if destURL.lastPathComponent == "manifest.json" {
                    importedManifestDirs.insert(parent)
                }
            }
        }
        
        loadSavedScansFromDisk()
        let count = importedManifestDirs.count
        statusMessage = count > 0 ? "Imported \(count) scan(s) from ZIP." : "No valid manifest.json found in ZIP."
        return count
    }
    
    /// Pure-Swift ZIP reader supporting method 0 (STORE) and method 8 (DEFLATE via Compression framework)
    private static func extractZipEntries(from data: Data) -> [(name: String, data: Data)] {
        var results: [(name: String, data: Data)] = []
        let bytes = [UInt8](data)
        let count = bytes.count
        
        func readU16(_ offset: Int) -> UInt16 {
            UInt16(bytes[offset]) | (UInt16(bytes[offset + 1]) << 8)
        }
        func readU32(_ offset: Int) -> UInt32 {
            UInt32(bytes[offset]) | (UInt32(bytes[offset + 1]) << 8) | (UInt32(bytes[offset + 2]) << 16) | (UInt32(bytes[offset + 3]) << 24)
        }
        
        var offset = 0
        while offset + 30 <= count {
            let sig = readU32(offset)
            if sig != 0x04034b50 { break } // End of local file headers
            let method = readU16(offset + 8)
            let compSize = Int(readU32(offset + 18))
            let uncompSize = Int(readU32(offset + 22))
            let nameLen = Int(readU16(offset + 26))
            let extraLen = Int(readU16(offset + 28))
            
            let nameStart = offset + 30
            let dataStart = nameStart + nameLen + extraLen
            let dataEnd = dataStart + compSize
            guard dataEnd <= count else { break }
            
            let nameBytes = bytes[nameStart..<(nameStart + nameLen)]
            let name = String(bytes: nameBytes, encoding: .utf8) ?? ""
            let compressedSlice = Data(bytes[dataStart..<dataEnd])
            
            if method == 0 {
                results.append((name: name, data: compressedSlice))
            } else if method == 8, uncompSize > 0 {
                var dst = [UInt8](repeating: 0, count: uncompSize)
                let decoded = compressedSlice.withUnsafeBytes { rawPtr -> Int in
                    guard let srcPtr = rawPtr.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                    return compression_decode_buffer(&dst, uncompSize, srcPtr, compressedSlice.count, nil, COMPRESSION_ZLIB)
                }
                if decoded > 0 {
                    results.append((name: name, data: Data(dst.prefix(decoded))))
                }
            }
            offset = dataEnd
        }
        return results
    }

    private static func createZipArchive(entries: [(name: String, data: Data)]) -> Data {
        var archive = Data()
        var centralDir = Data()
        var localOffset: UInt32 = 0
        
        func appendU16(_ d: inout Data, _ v: UInt16) { var le = v.littleEndian; withUnsafeBytes(of: &le) { d.append(contentsOf: $0) } }
        func appendU32(_ d: inout Data, _ v: UInt32) { var le = v.littleEndian; withUnsafeBytes(of: &le) { d.append(contentsOf: $0) } }
        func crc32(_ data: Data) -> UInt32 {
            var crc: UInt32 = 0xFFFFFFFF
            for b in data {
                crc ^= UInt32(b)
                for _ in 0..<8 { crc = (crc >> 1) ^ ((crc & 1) != 0 ? 0xEDB88320 : 0) }
            }
            return ~crc
        }
        
        for entry in entries {
            let nameData = Data(entry.name.utf8)
            let checksum = crc32(entry.data)
            let size = UInt32(entry.data.count)
            
            appendU32(&archive, 0x04034b50); appendU16(&archive, 20); appendU16(&archive, 0); appendU16(&archive, 0)
            appendU16(&archive, 0); appendU16(&archive, 0); appendU32(&archive, checksum); appendU32(&archive, size); appendU32(&archive, size)
            appendU16(&archive, UInt16(nameData.count)); appendU16(&archive, 0)
            archive.append(nameData); archive.append(entry.data)
            
            appendU32(&centralDir, 0x02014b50); appendU16(&centralDir, 20); appendU16(&centralDir, 20); appendU16(&centralDir, 0); appendU16(&centralDir, 0)
            appendU16(&centralDir, 0); appendU16(&centralDir, 0); appendU32(&centralDir, checksum); appendU32(&centralDir, size); appendU32(&centralDir, size)
            appendU16(&centralDir, UInt16(nameData.count)); appendU16(&centralDir, 0); appendU16(&centralDir, 0)
            appendU16(&centralDir, 0); appendU16(&centralDir, 0); appendU32(&centralDir, 0); appendU32(&centralDir, localOffset)
            centralDir.append(nameData)
            localOffset = UInt32(archive.count)
        }
        
        let cdOffset = UInt32(archive.count)
        let cdSize = UInt32(centralDir.count)
        archive.append(centralDir)
        appendU32(&archive, 0x06054b50); appendU16(&archive, 0); appendU16(&archive, 0)
        appendU16(&archive, UInt16(entries.count)); appendU16(&archive, UInt16(entries.count))
        appendU32(&archive, cdSize); appendU32(&archive, cdOffset); appendU16(&archive, 0)
        return archive
    }
}

// MARK: - 7. UIKit / SceneKit Bridges
struct ARScanViewContainer: UIViewRepresentable {
    let arView: ARView
    var showMesh: Bool
    var onTap: (CGPoint) -> Void
    
    func makeUIView(context: Context) -> ARView {
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap(_:)))
        arView.addGestureRecognizer(tap)
        return arView
    }
    
    func updateUIView(_ uiView: ARView, context: Context) {
        if showMesh {
            uiView.debugOptions.insert(.showSceneUnderstanding)
        } else {
            uiView.debugOptions.remove(.showSceneUnderstanding)
        }
    }
    
    func makeCoordinator() -> Coordinator { Coordinator(onTap: onTap) }
    
    class Coordinator: NSObject {
        var onTap: (CGPoint) -> Void
        init(onTap: @escaping (CGPoint) -> Void) { self.onTap = onTap }
        @objc func handleTap(_ gesture: UITapGestureRecognizer) {
            onTap(gesture.location(in: gesture.view))
        }
    }
}

struct SceneKitOBJViewer: UIViewRepresentable {
    let url: URL
    let pins: [SpatialPin]
    let measurements: [TwinMeasurement]
    
    func makeUIView(context: Context) -> SCNView {
        let scnView = SCNView()
        scnView.allowsCameraControl = true
        scnView.autoenablesDefaultLighting = true
        scnView.backgroundColor = .black
        
        if let scene = try? SCNScene(url: url, options: nil) {
            for pin in pins {
                let sphere = SCNSphere(radius: 0.06)
                sphere.firstMaterial?.diffuse.contents = UIColor(pin.category.badgeColor)
                let node = SCNNode(geometry: sphere)
                node.position = SCNVector3(pin.posX, pin.posY, pin.posZ)
                scene.rootNode.addChildNode(node)
            }
            scnView.scene = scene
        }
        return scnView
    }
    
    func updateUIView(_ uiView: SCNView, context: Context) {}
}

struct TwinShareSheet: UIViewControllerRepresentable {
    var items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

struct TwinActionButtonStyle: ButtonStyle {
    var color: Color
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundColor(.white)
            .frame(maxWidth: .infinity)
            .padding()
            .background(color)
            .cornerRadius(12)
            .scaleEffect(configuration.isPressed ? 0.96 : 1.0)
    }
}
