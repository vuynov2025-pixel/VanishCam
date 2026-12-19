import SwiftUI
import AVFoundation
import Metal
import UIKit

@main
struct VanishApp: App {
    var body: some Scene {
        WindowGroup { Studio().preferredColorScheme(.dark) }
    }
}

final class Monitor: UIView {
    override class var layerClass: AnyClass { CAMetalLayer.self }
    var surface: CAMetalLayer { layer as! CAMetalLayer }
    weak var camera: Camera?
    override func layoutSubviews() {
        super.layoutSubviews()
        guard let window, bounds.width > 0 else { return }
        let landscape = bounds.width > bounds.height
        let size = landscape ? CGSize(width:1920,height:1080) : CGSize(width:1080,height:1920)
        if surface.drawableSize != size { surface.drawableSize = size }
        let direction: AVCaptureVideoOrientation
        switch window.windowScene?.interfaceOrientation {
        case .landscapeLeft: direction = .landscapeLeft
        case .landscapeRight: direction = .landscapeRight
        case .portraitUpsideDown: direction = .portraitUpsideDown
        default: direction = .portrait
        }
        camera?.orient(direction)
    }
}
struct Preview: UIViewRepresentable {
    let camera: Camera
    func makeUIView(context: Context) -> Monitor {
        let v = Monitor()
        v.camera = camera; v.surface.device = camera.device
        v.surface.pixelFormat = .bgra8Unorm; v.surface.framebufferOnly = false
        v.surface.contentsGravity = .resizeAspect
        v.surface.isOpaque = true
        camera.attach(v.surface)
        return v
    }
    func updateUIView(_ uiView: Monitor,context: Context) {}
}

struct Studio: View {
    @StateObject private var cam = Camera()
    @Environment(\.scenePhase) private var lifecycle
    @State private var settings = false
    @State private var choosing = false
    @State private var clean = false
    private let accent = Color(red:0.98,green:0.37,blue:0.29)
    private var tip: String {
        switch cam.status.phase {
        case .live: return "Поставьте iPhone неподвижно и нажмите «Фон»"
        case .calibrating: return "Выйдите из кадра · \(cam.status.seconds)"
        case .ready: return cam.options.gestures ? cam.options.mode.hint : "Запустите эффект кнопкой"
        case .leaving: return "Исчезновение"
        case .returning: return "Возвращение"
        case .gone: return cam.options.mode.reversible && cam.options.gestures ? "Опустите руки и повторите жест" : "Нажмите «Вернуться»"
        }
    }
    private var available: Bool { cam.status.phase == .ready || cam.status.phase == .gone }
    var body: some View {
        GeometryReader { geo in
            let wide = geo.size.width > geo.size.height
            ZStack {
                Color.black
                Preview(camera:cam)
                    .aspectRatio(wide ? 16.0/9.0 : 9.0/16.0,contentMode:.fit)
                    .frame(maxWidth:.infinity,maxHeight:.infinity)
                    .contentShape(Rectangle()).onTapGesture { clean.toggle() }
                if !clean {
                    VStack(spacing:0) {
                        HStack(spacing:18) {
                            VStack(alignment:.leading,spacing:4) {
                                Text("VanishCam").font(.headline.weight(.bold))
                                Text(cam.status.size).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if cam.sharing { Image(systemName:"dot.radiowaves.left.and.right").foregroundStyle(accent) }
                            Button { cam.options.audio.toggle() } label: {
                                Image(systemName:cam.options.audio ? "speaker.wave.2.fill" : "speaker.slash.fill")
                            }.accessibilityLabel("Звук")
                            Button {
                                if let next = cam.lenses.firstIndex(where: { $0.position != cam.lenses[cam.options.lens].position }) {
                                    cam.options.lens = next
                                }
                            } label: { Image(systemName:"camera.rotate.fill") }
                            .accessibilityLabel("Перевернуть камеру").disabled(cam.lenses.count < 2)
                            Button { settings = true } label: { Image(systemName:"slider.horizontal.3") }
                                .accessibilityLabel("Параметры")
                        }
                        .font(.title3).padding(.horizontal,22).padding(.vertical,12)
                        .padding(.top,geo.safeAreaInsets.top)
                        .background(LinearGradient(colors:[.black.opacity(0.82),.clear],startPoint:.top,endPoint:.bottom))
                        Spacer()
                        VStack(spacing:wide ? 8 : 14) {
                            Text(cam.status.warning.isEmpty ? tip : cam.status.warning).font(.subheadline.weight(.medium))
                                .multilineTextAlignment(.center).shadow(radius:4)
                            if cam.status.held > 0 {
                                ProgressView(value:cam.status.held).frame(width:145).tint(accent)
                            }
                            HStack(spacing:12) {
                                Button {
                                    cam.pauseGestures(true)
                                    choosing = true
                                } label: {
                                    Label(cam.options.mode.name,systemImage:cam.options.mode.icon)
                                        .frame(minHeight:44).padding(.horizontal,12).background(.thinMaterial,in:Capsule())
                                }
                                Button { cam.calibrate() } label: {
                                    Label("Фон",systemImage:"timer").frame(minHeight:44)
                                        .padding(.horizontal,12).background(.thinMaterial,in:Capsule())
                                }
                                .disabled(cam.status.phase == .calibrating)
                                if cam.options.mode != .teleport {
                                    Button { cam.toggle() } label: {
                                        Text(cam.status.phase == .gone ? "Вернуться" : "Исчезнуть")
                                            .foregroundStyle(.black).frame(minHeight:44)
                                            .padding(.horizontal,14).background(available ? accent : Color.gray,in:Capsule())
                                    }.disabled(!available)
                                }
                            }.font(.subheadline.bold()).lineLimit(1).minimumScaleFactor(0.65)
                        }
                        .padding(.horizontal,12).padding(.vertical,14).frame(maxWidth:.infinity)
                        .padding(.bottom,geo.safeAreaInsets.bottom)
                        .background(LinearGradient(colors:[.clear,.black.opacity(0.91)],startPoint:.top,endPoint:.bottom))
                    }.foregroundStyle(.white)
                }
                if !cam.fault.isEmpty {
                    VStack(spacing:18) {
                        Image(systemName:"camera.fill").font(.largeTitle)
                        Text(cam.fault).multilineTextAlignment(.center)
                        Button("Повторить") { cam.resume() }
                        Button("Настройки iPhone") {
                            if let url = URL(string:UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                        }
                    }.padding(28).background(.regularMaterial,in:RoundedRectangle(cornerRadius:22)).padding()
                }
            }.ignoresSafeArea()
        }
        .statusBarHidden(true).persistentSystemOverlays(clean ? .hidden : .automatic)
        .sheet(isPresented:$choosing,onDismiss:{ cam.pauseGestures(false) }) {
            EffectList(current:cam.options.mode) { selected in
                cam.choose(selected)
                choosing = false
            }.presentationDetents([.medium,.large])
        }
        .sheet(isPresented:$settings) { Preferences(cam:cam) }
        .onChange(of:lifecycle) { _,phase in
            if phase == .active { cam.resume() }
            if phase == .background { clean = false; cam.suspend() }
        }
    }
}

struct Preferences: View {
    @ObservedObject var cam: Camera
    @Environment(\.dismiss) var dismiss
    var body: some View {
        NavigationStack {
            Form {
                Section("Камера") {
                    Picker("Объектив",selection:$cam.options.lens) {
                        ForEach(cam.lenses.indices,id:\.self) { i in Text(cam.lenses[i].localizedName).tag(i) }
                    }
                    Picker("Кадров в секунду",selection:$cam.options.rate) {
                        Text("30").tag(30); Text("60").tag(60)
                    }
                    Toggle("Зеркало спереди",isOn:$cam.options.mirror)
                    Text("После поворота или смены камеры заново снимите фон.").font(.footnote)
                }
                Section("Эффекты") {
                    Picker("Детализация стаи",selection:$cam.options.quality) {
                        Text("Низкая").tag(0); Text("Средняя").tag(1); Text("Высокая").tag(2)
                    }
                    Toggle("Звук",isOn:$cam.options.audio)
                    Toggle("Световые вспышки",isOn:$cam.options.flashes)
                    Toggle("Живой фон в режиме ворон",isOn:$cam.options.liveRoom)
                    if cam.options.liveRoom {
                        Text("Если распознавание потеряет силуэт, человек может стать виден. Для надёжного скрытия оставьте фон статичным.").font(.footnote)
                    }
                    Toggle("Жесты",isOn:$cam.options.gestures).disabled(cam.options.mode == .teleport)
                    Stepper("Телепорт · \(cam.options.hold, specifier:"%.1f") с",value:$cam.options.hold,in:0.1...5.0,step:0.1)
                    Text("Распознано кистей: \(cam.status.hands)").font(.footnote)
                }
                Section("OBS по Wi-Fi") {
                    Text("Только для доверенной сети. Изображение передаётся по HTTP без шифрования. Любой, кто получит ссылку в этой сети, сможет смотреть видео. Звук остаётся на телефоне.").font(.footnote)
                    Toggle("Передавать видео",isOn:Binding(get:{ cam.sharing },set:{ cam.setStream($0) }))
                    if !cam.link.isEmpty { Text(cam.link).font(.caption.monospaced()).textSelection(.enabled) }
                    if cam.link.hasPrefix("http://") {
                        Button("Скопировать адрес") { UIPasteboard.general.string = cam.link }
                        Text("Добавьте в OBS источник «Браузер». При выключении передачи адрес сбрасывается.").font(.footnote)
                    }
                }
                Section("Как снимать") {
                    Text("Снимите пустую комнату за 4 секунды. Вернитесь в кадр и выполните жест. Коснитесь видео, чтобы спрятать или вернуть кнопки.")
                    ForEach(Effect.allCases) { e in
                        VStack(alignment:.leading) { Text(e.name).bold(); Text(e.hint).font(.footnote) }
                    }
                }
            }.navigationTitle("Параметры")
                .toolbar { Button("Готово") { dismiss() } }
        }
    }
}

// Kept outside the per-frame preview. Each row handles the whole tap area.
private struct EffectList: View {
    let current: Effect
    let pick: (Effect) -> Void
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing:4) {
                    ForEach(Effect.allCases) { mode in
                        Button {
                            pick(mode)
                        } label: {
                            HStack(spacing:16) {
                                Image(systemName:mode.icon).frame(width:26)
                                VStack(alignment:.leading,spacing:4) {
                                    Text(mode.name).font(.headline)
                                    Text(mode.hint).font(.footnote).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if mode == current { Image(systemName:"checkmark.circle.fill").foregroundStyle(.orange) }
                            }
                            .frame(maxWidth:.infinity,minHeight:52,alignment:.leading)
                            .padding(.horizontal,18).padding(.vertical,6)
                            .contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }
            }.navigationTitle("Эффект").navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("Закрыть") { dismiss() } }
        }
    }
}
