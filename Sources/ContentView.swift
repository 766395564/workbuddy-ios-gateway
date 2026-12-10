import SwiftUI

struct ContentView: View {
    @EnvironmentObject var engine: GatewayEngine

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {

                    statusCard
                    endpointCard
                    usageCard
                    logCard

                }
                .padding(16)
            }
            .navigationTitle("WorkBuddy 网关")
            .navigationBarTitleDisplayMode(.inline)
        }
        .navigationViewStyle(.stack)
    }

    private var statusCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Circle()
                    .fill(engine.isRunning ? Color.green : Color.red)
                    .frame(width: 10, height: 10)
                Text(engine.isRunning ? "运行中" : "已停止")
                    .font(.headline)
                Spacer()
                Button(engine.isRunning ? "停止" : "启动") {
                    engine.isRunning ? engine.stop() : engine.start()
                }
                .buttonStyle(.bordered)
            }
            if !engine.lastError.isEmpty {
                Text(engine.lastError)
                    .font(.caption)
                    .foregroundColor(.red)
            }
        }
        .padding()
        .background(Color(.secondarySystemBackground))
        .cornerRadius(12)
    }

    private var endpointCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("接口地址").font(.subheadline).foregroundColor(.secondary)
            Text(engine.baseURL)
                .font(.system(.body, design: .monospaced))
                .textSelection(.enabled)
            Divider()
            Text("可用的端点").font(.subheadline).foregroundColor(.secondary)
            ForEach(["GET  /healthz", "GET  /v1/models", "POST /v1/chat/completions"], id: \.self) { line in
                Text(line).font(.system(.footnote, design: .monospaced))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(Color(.secondarySystemBackground))
        .cornerRadius(12)
    }

    private var usageCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("怎么用").font(.subheadline).foregroundColor(.secondary)
            Text("在其他 App 里把 Base URL 填成上面的地址，API Key 随便填（本地不限）。")
                .font(.footnote)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(Color(.secondarySystemBackground))
        .cornerRadius(12)
    }

    private var logCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("请求日志").font(.subheadline).foregroundColor(.secondary)
                Spacer()
                Button("清空") { engine.logs.removeAll() }
                    .font(.caption)
            }
            if engine.logs.isEmpty {
                Text("暂无请求").font(.footnote).foregroundColor(.secondary)
            } else {
                ForEach(Array(engine.logs.suffix(50).enumerated()), id: \.offset) { _, line in
                    Text(line)
                        .font(.system(size: 11, design: .monospaced))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .padding()
        .background(Color(.secondarySystemBackground))
        .cornerRadius(12)
    }
}
