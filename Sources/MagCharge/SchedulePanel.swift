import ChargeCore
import SwiftUI

/// 管理任务列表与调度偏好，执行结果由应用模型持久化。
struct SchedulePanel: View {
    @ObservedObject var model: AppModel
    @State private var creating = false

    /// 展示启停、删除及新建入口。
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Toggle(model.text("启动或唤醒时补跑错过的任务", "Run missed tasks on launch or wake"),
                   isOn: $model.options.catchUp)
            HStack {
                Text(model.text("任务在 MagCharge 运行时执行。", "Tasks run while MagCharge is open."))
                    .font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button(model.text("新建", "New task"), systemImage: "plus") { creating = true }
                    .buttonStyle(.borderedProminent)
            }
            if model.tasks.isEmpty {
                Text(model.text("暂无定时任务", "No scheduled tasks")).foregroundStyle(.secondary)
                    .padding(.vertical, 18)
            }
            ForEach($model.tasks) { $task in
                HStack {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(task.name).font(.headline)
                        Text("\(task.action.title(model)) · \(task.recurrence.title(model))")
                        Text(task.start.formatted())
                    }
                    .font(.callout)
                    Spacer()
                    Toggle(model.text("启用", "Enabled"), isOn: $task.enabled).labelsHidden()
                    Button(role: .destructive) { model.tasks.removeAll { $0.id == task.id } } label: {
                        Image(systemName: "trash")
                    }
                    .help(model.text("删除任务", "Delete task"))
                }
                .padding(12)
                .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 10))
            }
        }
        .sheet(isPresented: $creating) { NewTaskForm(model: model) }
    }
}

/// 新建任务所需的动作、日期和重复条件。
private struct NewTaskForm: View {
    @ObservedObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var action = ScheduledAction.setLimit
    @State private var recurrence = TaskRecurrence.once
    @State private var start = Calendar.current.date(byAdding: .minute, value: 5, to: .now) ?? .now
    @State private var percent = 80
    @State private var days: Set<Int> = []
    @State private var confirmLow = false

    /// 只有有效任务可以提交，低于 80% 的限充值沿用确认设置。
    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            Text(model.text("新建定时任务", "New scheduled task")).font(.title2.bold())
            Form {
                TextField(model.text("任务名称", "Task name"), text: $name)
                Picker(model.text("动作", "Action"), selection: $action) {
                    ForEach(ScheduledAction.allCases, id: \.self) { Text($0.title(model)).tag($0) }
                }
                if action == .setLimit || action == .discharge {
                    Stepper("\(model.text("目标", "Target")) · \(percent)%", value: $percent, in: ChargeSettings.limits)
                }
                DatePicker(model.text("开始", "Start"), selection: $start, displayedComponents: [.date, .hourAndMinute])
                Picker(model.text("重复", "Repeat"), selection: $recurrence) {
                    ForEach(TaskRecurrence.allCases, id: \.self) { Text($0.title(model)).tag($0) }
                }
                if recurrence == .weekdays {
                    HStack {
                        ForEach(1...7, id: \.self) { day in
                            Toggle(Calendar.current.shortWeekdaySymbols[day - 1],
                                   isOn: Binding(get: { days.contains(day) },
                                                 set: { if $0 { days.insert(day) } else { days.remove(day) } }))
                        }
                    }
                }
            }
            HStack {
                Spacer()
                Button(model.text("取消", "Cancel")) { dismiss() }
                Button(model.text("保存", "Save")) {
                    if action == .setLimit && percent < 80 && model.options.confirmLowLimit { confirmLow = true }
                    else { save() }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                          || (recurrence == .weekdays && days.isEmpty))
            }
        }
        .padding(22)
        .frame(width: 470)
        .alert(model.text("确认低于 80% 的上限", "Confirm a limit below 80%"), isPresented: $confirmLow) {
            Button(model.text("保存", "Save")) { save() }
            Button(model.text("取消", "Cancel"), role: .cancel) {}
        }
    }

    /// 统一以本地分钟起点登记任务。
    private func save() {
        let minute = Calendar.current.dateInterval(of: .minute, for: start)?.start ?? start
        var task = ChargeTask(name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                              start: minute, recurrence: recurrence, action: action)
        task.percent = percent
        task.weekdays = days
        model.tasks.append(task)
        dismiss()
    }
}

/// 用同一语言显示任务操作及执行历史。
struct TaskHistoryRows: View {
    @ObservedObject var model: AppModel

    /// 展示最近执行结果及精确时间。
    var body: some View {
        if model.taskRuns.isEmpty {
            Text(model.text("暂无任务记录", "No task runs")).foregroundStyle(.secondary)
        }
        ForEach(model.taskRuns.prefix(24)) { run in
            LabeledContent("\(run.name) · \(run.action.title(model))") {
                Text("\(run.outcome.title(model)) · \(run.time.formatted())")
            }
            .font(.callout)
        }
    }
}

extension ScheduledAction {
    /// 显示动作对应的中英文名称。
    @MainActor func title(_ model: AppModel) -> String {
        switch self {
        case .setLimit: model.text("设置充电上限", "Set charge limit")
        case .calibrate: model.text("开始校准", "Start calibration")
        case .topUp: model.text("一键充满", "Top up")
        case .pause: model.text("暂停充电", "Pause charging")
        case .discharge: model.text("放电到目标", "Discharge to target")
        }
    }
}

extension TaskRecurrence {
    /// 显示重复规则名称。
    @MainActor func title(_ model: AppModel) -> String {
        switch self {
        case .daily: model.text("每天", "Daily")
        case .weekdays: model.text("指定星期", "Selected weekdays")
        case .weekly: model.text("每周", "Weekly")
        case .biweekly: model.text("每两周", "Every two weeks")
        case .monthly: model.text("每月", "Monthly")
        case .once: model.text("一次", "Once")
        }
    }
}

extension TaskRunOutcome {
    /// 将执行回执及中断状态呈现给用户。
    @MainActor func title(_ model: AppModel) -> String {
        switch self {
        case .pending: model.text("等待回执", "Awaiting confirmation")
        case .succeeded: model.text("成功", "Succeeded")
        case .failed: model.text("失败", "Failed")
        case .unconfirmed: model.text("结果未确认", "Unconfirmed")
        }
    }
}
