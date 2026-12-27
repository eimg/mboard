import CoreFoundation
import UIKit
import WebKit

@MainActor
protocol DictationAudioCapture: AnyObject {
    var onStarted: ((Double) -> Void)? { get set }
    var onAudio: ((Data, Float) -> Void)? { get set }
    var onInterrupted: ((String) -> Void)? { get set }
    var onFailed: ((String) -> Void)? { get set }
    func attach(to hostView: UIView)
    func detach()
    func start(in hostView: UIView)
    func stop()
}

/// Captures microphone audio inside a keyboard extension by running `getUserMedia` in a
/// hidden 1×1 `WKWebView`. WebKit performs capture in its own out-of-process WebContent and
/// GPU processes under the containing app's microphone permission, avoiding the keyboard
/// extension process restrictions that block `AVAudioEngine`.
///
/// Loads only inline HTML on a reserved `.invalid` origin and blocks all external navigation.
/// Emits 16 kHz mono Int16 PCM chunks and RMS energy levels via `onAudio`.
@MainActor
final class WebAudioCapture: NSObject, DictationAudioCapture {
    static let sampleRate: Double = 16_000
    private static let originHost = "keyboard-dictation.invalid"
    private static let baseURL = URL(string: "https://\(originHost)/")!
    private static let handlerName = "capture"

    var onStarted: ((_ sampleRate: Double) -> Void)?
    var onAudio: ((_ pcmInt16: Data, _ rms: Float) -> Void)?
    var onInterrupted: ((_ reason: String) -> Void)?
    var onFailed: ((_ reason: String) -> Void)?

    private var webView: WKWebView?
    private var isReady = false
    private var isActive = false
    private var pendingToken: Int?
    private var activeToken = 0
    private var nextToken = 0
    private var heartbeat: Timer?
    private var startTimeout: Timer?

    var isAttached: Bool { webView?.superview != nil }

    /// Attach a 1×1 translucent `WKWebView` into the keyboard's active window hierarchy.
    /// WebKit throttles hidden or detached views, so it stays in-window at `alpha = 0.01`.
    func attach(to hostView: UIView) {
        if let existing = webView {
            if existing.superview !== hostView {
                existing.removeFromSuperview()
                hostView.addSubview(existing)
                hostView.sendSubviewToBack(existing)
            }
            if !isReady && !existing.isLoading {
                loadInlinePage(in: existing)
            }
            return
        }
        let configuration = WKWebViewConfiguration()
        configuration.allowsInlineMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = []
        configuration.websiteDataStore = .nonPersistent()
        configuration.userContentController.add(WeakScriptMessageHandler(self), name: Self.handlerName)

        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 1, height: 1), configuration: configuration)
        view.uiDelegate = self
        view.navigationDelegate = self
        view.alpha = 0.01
        view.isOpaque = false
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = false
        view.accessibilityElementsHidden = true
        hostView.addSubview(view)
        hostView.sendSubviewToBack(view)
        webView = view
        loadInlinePage(in: view)
    }

    func detach() {
        stop()
        guard let webView else { return }
        webView.stopLoading()
        webView.uiDelegate = nil
        webView.navigationDelegate = nil
        webView.configuration.userContentController.removeScriptMessageHandler(forName: Self.handlerName)
        webView.removeFromSuperview()
        self.webView = nil
        isReady = false
    }

    func start(in hostView: UIView) {
        attach(to: hostView)
        stopTimers()
        nextToken += 1
        let token = nextToken
        activeToken = token
        isActive = true

        startTimeout = Timer.scheduledTimer(withTimeInterval: 5, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.isActive, self.activeToken == token else { return }
                self.stop()
                self.onFailed?("WebAudioCapture · start timeout")
            }
        }

        if isReady {
            pendingToken = nil
            invokeStart(token: token)
        } else {
            pendingToken = token
        }
    }

    func stop() {
        let wasActive = isActive || pendingToken != nil
        stopTimers()
        pendingToken = nil
        isActive = false
        activeToken = 0
        if wasActive, isReady {
            webView?.evaluateJavaScript("window.stopCapture && window.stopCapture(); 0", completionHandler: nil)
        }
    }

    private func invokeStart(token: Int) {
        guard let webView, isActive, activeToken == token else { return }
        heartbeat?.invalidate()
        heartbeat = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.isActive, self.activeToken == token else { return }
                self.webView?.evaluateJavaScript("window.captureHeartbeat && window.captureHeartbeat(\(token)); 0",
                                                 completionHandler: nil)
            }
        }
        webView.evaluateJavaScript("window.startCapture(\(token)); 0") { [weak self] _, error in
            guard let error else { return }
            MainActor.assumeIsolated {
                guard let self, self.isActive, self.activeToken == token else { return }
                self.stop()
                self.onFailed?("WebAudioCapture.eval · \(error.localizedDescription)")
            }
        }
    }

    private func loadInlinePage(in webView: WKWebView) {
        isReady = false
        webView.loadHTMLString(Self.pageHTML, baseURL: Self.baseURL)
    }

    private func stopTimers() {
        heartbeat?.invalidate()
        heartbeat = nil
        startTimeout?.invalidate()
        startTimeout = nil
    }

    func handleMessage(_ body: Any, from source: WKWebView?) {
        // A queued ready message must not start a replacement page before it has loaded.
        guard let webView, source === webView, let message = body as? [String: Any],
              let type = message["type"] as? String else { return }
        if type == "ready" {
            isReady = true
            if let token = pendingToken, isActive, activeToken == token {
                pendingToken = nil
                invokeStart(token: token)
            }
            return
        }
        guard isActive, let token = message["token"] as? NSNumber,
              CFGetTypeID(token) == CFNumberGetTypeID(), token == NSNumber(value: activeToken) else { return }
        switch type {
        case "started":
            let hardwareRate = (message["sampleRate"] as? NSNumber)?.doubleValue ?? Self.sampleRate
            guard hardwareRate > 0, hardwareRate < Double(Int.max) else { return }
            startTimeout?.invalidate()
            startTimeout = nil
            onStarted?(hardwareRate)
        case "audio":
            guard let base64 = message["data"] as? String,
                  let data = Data(base64Encoded: base64), !data.isEmpty,
                  data.count.isMultiple(of: MemoryLayout<Int16>.size) else { return }
            let rms = (message["rms"] as? NSNumber)?.floatValue ?? 0
            guard rms.isFinite, rms >= 0 else { return }
            onAudio?(data, rms)
        case "interrupted":
            let reason = message["reason"] as? String ?? "interrupted"
            stop()
            onInterrupted?(reason)
        case "failed":
            let reason = message["reason"] as? String ?? "unknown"
            stop()
            onFailed?(reason)
        default:
            break
        }
    }

    private static let pageHTML = """
    <!doctype html>
    <html>
    <head><meta charset="utf-8"></head>
    <body>
    <script>
    (() => {
      const targetRate = \(Int(sampleRate));
      const post = message => {
        try { window.webkit.messageHandlers.\(handlerName).postMessage(message); } catch (_) {}
      };
      const encodeInt16 = samples => {
        const bytes = new Uint8Array(samples.buffer, samples.byteOffset, samples.byteLength);
        let binary = '';
        for (let i = 0; i < bytes.length; i += 0x8000) {
          binary += String.fromCharCode.apply(null, bytes.subarray(i, i + 0x8000));
        }
        return btoa(binary);
      };

      let currentToken = 0;
      let lastHeartbeat = 0;
      let cleanupCurrent = () => {};

      window.captureHeartbeat = token => {
        if (token === currentToken) lastHeartbeat = performance.now();
      };

      window.stopCapture = () => {
        currentToken = 0;
        cleanupCurrent();
      };

      window.addEventListener('pagehide', () => {
        const token = currentToken;
        currentToken = 0;
        cleanupCurrent();
        if (token) post({ type: 'interrupted', token, reason: 'pagehide' });
      });

      window.startCapture = async token => {
        cleanupCurrent();
        currentToken = token;
        let stopping = false;
        let stream = null;
        let context = null;
        let source = null;
        let processor = null;
        let sink = null;
        let watchdog = null;
        const audioSession = navigator.audioSession;

        const cleanup = () => {
          if (stopping) return;
          stopping = true;
          if (watchdog) { clearInterval(watchdog); watchdog = null; }
          if (processor) { processor.onaudioprocess = null; try { processor.disconnect(); } catch (_) {} processor = null; }
          if (source) { try { source.disconnect(); } catch (_) {} source = null; }
          if (sink) { try { sink.disconnect(); } catch (_) {} sink = null; }
          if (stream) {
            stream.getTracks().forEach(track => { track.onended = null; try { track.stop(); } catch (_) {} });
            stream = null;
          }
          if (context) {
            context.onstatechange = null;
            context.close().catch(() => {});
            context = null;
          }
          if (audioSession) {
            audioSession.onstatechange = null;
          }
        };

        cleanupCurrent = cleanup;

        const interrupted = reason => {
          if (stopping || currentToken !== token) return;
          currentToken = 0;
          cleanup();
          post({ type: 'interrupted', token, reason });
        };

        try {
          if (!navigator.mediaDevices || !navigator.mediaDevices.getUserMedia) {
            throw new Error('navigator.mediaDevices.getUserMedia unavailable');
          }

          // Native capture can disappear while permission or AudioContext.resume is pending.
          lastHeartbeat = performance.now();
          watchdog = setInterval(() => {
            if (performance.now() - lastHeartbeat > 3000) interrupted('native-heartbeat-expired');
          }, 500);

          try {
            stream = await navigator.mediaDevices.getUserMedia({
              audio: { echoCancellation: false, noiseSuppression: false, autoGainControl: false }
            });
          } catch (constraintError) {
            if (stopping || currentToken !== token) return;
            if (constraintError && constraintError.name === 'OverconstrainedError') {
              stream = await navigator.mediaDevices.getUserMedia({ audio: true });
            } else {
              throw constraintError;
            }
          }

          if (stopping || currentToken !== token) {
            stream.getTracks().forEach(t => t.stop());
            return;
          }

          const track = stream.getAudioTracks()[0];
          if (!track) throw new Error('No audio track returned');
          track.onended = () => interrupted('track-ended');

          const AudioCtx = window.AudioContext || window.webkitAudioContext;
          if (!AudioCtx) throw new Error('AudioContext unavailable');
          // Defer AudioContext creation until recording starts so typing never disturbs audio routes.
          context = new AudioCtx({ latencyHint: 'interactive' });
          await context.resume();
          if (stopping || currentToken !== token) { cleanup(); return; }

          // Pull the graph through an AnalyserNode without connecting to context.destination:
          // in WebKit, an unconnected destination avoids Now Playing eligibility (no Dynamic Island
          // speaker pill) while still overriding background suspension inside a keyboard extension.
          processor = context.createScriptProcessor(2048, 1, 1);
          sink = context.createAnalyser();
          processor.connect(sink);
          source = context.createMediaStreamSource(stream);
          source.connect(processor);

          context.onstatechange = () => {
            if (context && context.state !== 'running') interrupted('context-' + context.state);
          };
          if (audioSession) {
            audioSession.onstatechange = () => {
              if (audioSession.state === 'interrupted') interrupted('audio-session-interrupted');
            };
          }

          const step = context.sampleRate / targetRate;
          if (!Number.isFinite(step) || step <= 0) throw new Error('Invalid microphone rate');
          let previous;
          let position = 0;
          let sum = 0;
          let count = 0;

          processor.onaudioprocess = event => {
            if (stopping || currentToken !== token) return;
            const input = event.inputBuffer.getChannelData(0);
            const output = new Int16Array(Math.ceil(input.length / step) + 1);
            let written = 0;
            let energy = 0;
            for (let i = 0; i < input.length; i++) {
              const sample = input[i];
              energy += sample * sample;
              sum += sample;
              count += 1;
              position += 1;
              if (position >= step) {
                const avg = sum / count;
                // A narrowband input can span multiple 16 kHz samples. Interpolate
                // across callback boundaries without changing the downsampling path.
                do {
                  position -= step;
                  const value = step < 1 && previous !== undefined
                    ? avg + (previous - avg) * position : avg;
                  output[written++] = Math.max(-1, Math.min(1, value)) * 32767;
                } while (position >= step);
                previous = avg;
                sum = 0;
                count = 0;
              }
            }
            if (written > 0) {
              const rms = Math.sqrt(energy / input.length);
              post({ type: 'audio', token, data: encodeInt16(output.subarray(0, written)), rms });
            }
          };

          post({ type: 'started', token, sampleRate: context.sampleRate });
        } catch (error) {
          if (stopping || currentToken !== token) return;
          currentToken = 0;
          cleanup();
          const detail = error && error.name ? (error.name + ': ' + (error.message || '')) : String(error);
          post({ type: 'failed', token, reason: detail });
        }
      };

      post({ type: 'ready' });
    })();
    </script>
    </body>
    </html>
    """
}

extension WebAudioCapture: WKUIDelegate, WKNavigationDelegate {
    func webView(
        _ webView: WKWebView,
        requestMediaCapturePermissionFor origin: WKSecurityOrigin,
        initiatedByFrame frame: WKFrameInfo,
        type: WKMediaCaptureType,
        decisionHandler: @escaping (WKPermissionDecision) -> Void
    ) {
        let allowed = isActive && webView === self.webView && type == .microphone
            && origin.protocol == "https" && origin.host == Self.originHost
        decisionHandler(allowed ? .grant : .deny)
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
        if navigationAction.navigationType == .other,
           navigationAction.request.url?.scheme == "https",
           navigationAction.request.url?.host == Self.originHost {
            decisionHandler(.allow)
        } else {
            decisionHandler(.cancel)
        }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        guard webView === self.webView else { return }
        let wasActive = isActive
        stop()
        isReady = false
        if wasActive {
            onInterrupted?("web-content-process-terminated")
        }
        if webView === self.webView, !isActive { loadInlinePage(in: webView) }
    }
}

/// Breaks the retain cycle between `WKUserContentController` and its message handler.
private final class WeakScriptMessageHandler: NSObject, WKScriptMessageHandler {
    weak var target: WebAudioCapture?
    init(_ target: WebAudioCapture) { self.target = target }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        MainActor.assumeIsolated { target?.handleMessage(message.body, from: message.webView) }
    }
}
