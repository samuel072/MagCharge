import ChargeCore
import SwiftUI

/// 管理任务列表与调度偏好，执行结果由应用模型持久化。
struct SchedulePanel: View {
    @ObservedObject var model: AppModel
    @State private var editor: ScheduleTemplate?
    @Environment(\.colorScheme) private var scheme

    /// 展示任务启停、删除、新建及可编辑的模板。
    var body: some View {
        let palette = PrototypePalette(scheme: scheme)
        VStack(alignment: .leading, spacing: 16) {
            PrototypeCard {
                HStack {
                    Text(model.text("定时任务列表", "Scheduled tasks")).font(.system(size: 16, weight: .semibold))
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button(model.text("添加任务", "Add task"), systemImage: "plus") { editor = .blank }
                        .buttonStyle(PrototypeButtonStyle(prominent: true))
                }
                if model.tasks.isEmpty {
                    Text(model.text("暂无定时任务", "No scheduled tasks"))
                        .foregroundStyle(palette.secondary).padding(.vertical, 16)
                }
                VStack(spacing: 0) {
                    ForEach($model.tasks) { $task in
                        let detail = "\(task.action.title(model)) · \(task.recurrence.title(model)) · \(task.start.formatted())"
                        let enableTask = model.text("启用 · \(task.name)", "Enable · \(task.name)")
                        PrototypeSettingRow(task.name, detail: detail) {
                            HStack {
                                Toggle(enableTask, isOn: $task.enabled)
                                    .toggleStyle(PrototypeSwitchStyle(title: enableTask))
                                Button(role: .destructive) { model.tasks.removeAll { $0.id == task.id } } label: {
                                    Image(systemName: "trash")
                                }
                                .buttonStyle(.borderless)
                                .accessibilityLabel(model.text("删除任务 · \(task.name)", "Delete task · \(task.name)"))
                            }
                        }
                    }
                }
                let catchUp = model.text("启动或唤醒时补跑错过的任务", "Run missed tasks on launch or wake")
                PrototypeSettingRow(catchUp,
                                    detail: model.text("任务在 MagCharge 运行时执行。", "Tasks run while MagCharge is open."),
                                    divided: false) {
                    Toggle(catchUp, isOn: $model.options.catchUp)
                        .toggleStyle(PrototypeSwitchStyle(title: catchUp))
                }
            }
            PrototypeCard {
                Text(model.text("任务模板", "Task templates")).font(.system(size: 16, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                PrototypeDashboardRow(widths: [1, 1, 1], minimumColumnWidth: 130) {
                    ForEach(ScheduleTemplate.presets) { template in
                        Button { editor = template } label: {
                            Text(template.title(model))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(14)
                                .background(palette.soft, in: RoundedRectangle(cornerRadius: 14))
                                .contentShape(RoundedRectangle(cornerRadius: 14))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .sheet(item: $editor) { NewTaskForm(model: model, draft: $0.draft(model)) }
    }
}

/// 模板通过现有表单提交，选择模板时仅填充可修改的初始值。
private enum ScheduleTemplate: String, Identifiable {
    case blank, monthlyCalibration, weekdayLimit, nightlyDischarge

    static let presets: [Self] = [.monthlyCalibration, .weekdayLimit, .nightlyDischarge]

    /// 为当前编辑器提供稳定标识。
    var id: Self { self }

    /// 返回模板初始名称。
    @MainActor func title(_ model: AppModel) -> String {
        switch self {
        case .blank: ""
        case .monthlyCalibration: model.text("每月校准", "Monthly calibration")
        case .weekdayLimit: model.text("工作日 80% 限制", "Weekday 80% limit")
        case .nightlyDischarge: model.text("夜间放电", "Nightly discharge")
        }
    }

    /// 计算本地日历中的第一次执行时间及重复规则。
    @MainActor func draft(_ model: AppModel) -> ChargeTask {
        let calendar = Calendar.current
        let now = model.clock
        let fallback = now.addingTimeInterval(300)
        let name = title(model)
        switch self {
        case .blank:
            return ChargeTask(name: name, start: fallback, recurrence: .once, action: .setLimit)
        case .monthlyCalibration:
            let start = calendar.nextDate(after: now, matching: DateComponents(day: 1, hour: 9, minute: 0),
                                          matchingPolicy: .nextTime) ?? fallback
            return ChargeTask(name: name, start: start, recurrence: .monthly, action: .calibrate)
        case .weekdayLimit:
            let weekdays = 2...6
            let start = weekdays.compactMap { day in
                calendar.nextDate(after: now, matching: DateComponents(hour: 8, minute: 30, weekday: day),
                                  matchingPolicy: .nextTime)
            }.min() ?? fallback
            var task = ChargeTask(name: name, start: start, recurrence: .weekdays, action: .setLimit)
            task.weekdays = Set(weekdays)
            return task
        case .nightlyDischarge:
            let start = calendar.nextDate(after: now, matching: DateComponents(hour: 22, minute: 0),
                                          matchingPolicy: .nextTime) ?? fallback
            var task = ChargeTask(name: name, start: start, recurrence: .daily, action: .discharge)
            task.percent = model.settings.dischargeTarget ?? model.settings.limit
            return task
        }
    }
}

/// 新建任务所需的动作、日期和重复条件。
private struct NewTaskForm: View {
    @ObservedObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var action: ScheduledAction
    @State private var recurrence: TaskRecurrence
    @State private var start: Date
    @State private var percent: Int
    @State private var days: Set<Int>
    @State private var confirmLow = false

    /// 将模板或空白任务复制为可取消的表单草稿。
    init(model: AppModel, draft: ChargeTask) {
        self.model = model
        _name = State(initialValue: draft.name)
        _action = State(initialValue: draft.action)
        _recurrence = State(initialValue: draft.recurrence)
        _start = State(initialValue: draft.start)
        _percent = State(initialValue: draft.percent)
        _days = State(initialValue: draft.weekdays)
    }

    /// 只有有效任务可以提交，低于 80% 的限充值沿用确认设置。
    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            Text(model.text("新建定时任务", "New scheduled task")).font(.title2.bold())
            Form {
                TextField(model.text("任务名称", "Task name"), text: $name)
                LabeledContent(model.text("动作", "Action")) {
                    PrototypePicker(label: model.text("动作", "Action"), selection: $action,
                                    options: ScheduledAction.allCases) { $0.title(model) }
                }
                if action == .setLimit || action == .discharge {
                    Stepper("\(model.text("目标", "Target")) · \(percent)%", value: $percent, in: ChargeSettings.limits)
                }
                DatePicker(model.text("开始", "Start"), selection: $start, displayedComponents: [.date, .hourAndMinute])
                LabeledContent(model.text("重复", "Repeat")) {
                    PrototypePicker(label: model.text("重复", "Repeat"), selection: $recurrence,
                                    options: TaskRecurrence.allCases) { $0.title(model) }
                }
                if recurrence == .weekdays {
                    HStack {
                        ForEach(1...7, id: \.self) { day in
                            Toggle(Calendar.current.shortWeekdaySymbols[day - 1],
                                   isOn: Binding(get: { days.contains(day) },
                                                 set: { if $0 { days.insert(day) } else { days.remove(day) } }))
                                .toggleStyle(.checkbox)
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
                .buttonStyle(PrototypeButtonStyle(prominent: true))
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
