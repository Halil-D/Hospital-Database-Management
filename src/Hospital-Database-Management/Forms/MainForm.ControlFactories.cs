// ============================================================================
// Forms/MainForm.ControlFactories.cs — DPI-Aware WinForms Control Builders
// ============================================================================
// Concise factory helpers for creating consistently scaled Labels, ComboBoxes,
// TextBoxes, CheckBoxes, DateTimePickers, and Buttons across MainForm.
// ============================================================================

namespace MedicalProcedureTracker;

public sealed partial class MainForm
{
    // --- DPI-aware UI control factory helpers used throughout MainForm() and BuildLayout() ---
    private int S(int px) => LogicalToDeviceUnits(px);
    private Padding Pad(int l, int t, int r, int b) => new(S(l), S(t), S(r), S(b));
    private Label Lbl(string text) => new() { Text = text, AutoSize = true, Anchor = AnchorStyles.Left, Margin = Pad(6, 4, 2, 4) };
    private ComboBox Cmb(int w) => new() { Width = S(w), DropDownStyle = ComboBoxStyle.DropDownList, Anchor = AnchorStyles.Left, Margin = Pad(4, 4, 8, 4) };
    private TextBox Box(int w, string hint, bool pwd = false) => new() { Width = S(w), PlaceholderText = hint, UseSystemPasswordChar = pwd, Anchor = AnchorStyles.Left, Margin = Pad(3, 4, 6, 4) };
    private CheckBox Chk(string text, bool on = false) => new() { Text = text, Checked = on, AutoSize = true, Anchor = AnchorStyles.Left, Margin = Pad(6, 4, 4, 4) };
    private DateTimePicker Dtp() => new() { Width = S(120), Format = DateTimePickerFormat.Short, ShowCheckBox = true, Checked = false, Anchor = AnchorStyles.Left, Margin = Pad(2, 4, 6, 4) };
    private Button Btn(string text, int minWidth, bool en, EventHandler fn)
    {
        Button b = new()
        {
            Text = text,
            AutoSize = true,
            AutoSizeMode = AutoSizeMode.GrowAndShrink,
            MinimumSize = new Size(S(minWidth), S(28)),
            Padding = Pad(8, 0, 8, 0),
            Enabled = en,
            Anchor = AnchorStyles.Left,
            Margin = Pad(4, 3, 4, 3)
        };
        b.Click += fn;
        return b;
    }
}
