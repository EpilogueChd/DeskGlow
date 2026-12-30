using System;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Markup;
using System.Windows.Media;
using Microsoft.Win32;

namespace DeskGlow
{
    /// Colors that follow Windows' light or dark setting, plus small builders for rows.
    static class Ui
    {
        public static bool Dark;
        public static Brush Back = Brushes.White, Card = Brushes.White, Text = Brushes.Black, Soft = Brushes.Gray, Line = Brushes.Gray, Accent = Brushes.Blue;

        public static void LoadTheme()
        {
            try { Dark = Registry.GetValue(@"HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize", "AppsUseLightTheme", 1) is int v && v == 0; } catch (Exception) { }
            Back = B(Dark ? "#202020" : "#F3F3F3"); Card = B(Dark ? "#2D2D2D" : "#FFFFFF"); Text = B(Dark ? "#FFFFFF" : "#1B1B1B");
            Soft = B(Dark ? "#B8B8B8" : "#5D5D5D"); Line = B(Dark ? "#454545" : "#D6D6D6"); Accent = B(Dark ? "#60CDFF" : "#0067C0");
            var res = Application.Current.Resources;
            res.MergedDictionaries.Clear();
            string x = Styles.Replace("{BACK}", Back.ToString()).Replace("{CARD}", Card.ToString()).Replace("{TEXT}", Text.ToString())
                .Replace("{LINE}", Line.ToString()).Replace("{ACCENT}", Accent.ToString());
            res.MergedDictionaries.Add((ResourceDictionary)XamlReader.Parse(x));
        }

        static Brush B(string hex) { var b = new SolidColorBrush((Color)ColorConverter.ConvertFromString(hex)); b.Freeze(); return b; }

        const string Styles = @"<ResourceDictionary xmlns='http://schemas.microsoft.com/winfx/2006/xaml/presentation' xmlns:x='http://schemas.microsoft.com/winfx/2006/xaml'>
<Style TargetType='Button'><Setter Property='Foreground' Value='{TEXT}'/><Setter Property='Background' Value='{CARD}'/><Setter Property='BorderBrush' Value='{LINE}'/><Setter Property='Padding' Value='12,6'/><Setter Property='Margin' Value='0,0,6,6'/>
<Setter Property='Template'><Setter.Value><ControlTemplate TargetType='Button'><Border x:Name='b' Background='{TemplateBinding Background}' BorderBrush='{TemplateBinding BorderBrush}' BorderThickness='1' CornerRadius='4' Padding='{TemplateBinding Padding}'><ContentPresenter HorizontalAlignment='Center' VerticalAlignment='Center'/></Border>
<ControlTemplate.Triggers><Trigger Property='IsMouseOver' Value='True'><Setter TargetName='b' Property='BorderBrush' Value='{ACCENT}'/></Trigger><Trigger Property='IsKeyboardFocused' Value='True'><Setter TargetName='b' Property='BorderBrush' Value='{ACCENT}'/></Trigger><Trigger Property='IsPressed' Value='True'><Setter TargetName='b' Property='Opacity' Value='0.7'/></Trigger><Trigger Property='IsEnabled' Value='False'><Setter TargetName='b' Property='Opacity' Value='0.4'/></Trigger></ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter></Style>
<Style x:Key='Fill' TargetType='RepeatButton'><Setter Property='Focusable' Value='False'/><Setter Property='Template'><Setter.Value><ControlTemplate TargetType='RepeatButton'><Border Background='Transparent' Height='22'><Border Height='4' CornerRadius='2' Background='{TemplateBinding Background}'/></Border></ControlTemplate></Setter.Value></Setter></Style>
<Style TargetType='Slider'><Setter Property='IsMoveToPointEnabled' Value='True'/><Setter Property='Template'><Setter.Value><ControlTemplate TargetType='Slider'><Grid Height='24'><Track x:Name='PART_Track'>
<Track.DecreaseRepeatButton><RepeatButton Style='{StaticResource Fill}' Background='{ACCENT}' Command='Slider.DecreaseLarge'/></Track.DecreaseRepeatButton><Track.IncreaseRepeatButton><RepeatButton Style='{StaticResource Fill}' Background='{LINE}' Command='Slider.IncreaseLarge'/></Track.IncreaseRepeatButton>
<Track.Thumb><Thumb><Thumb.Template><ControlTemplate TargetType='Thumb'><Ellipse Width='16' Height='16' Fill='{ACCENT}' Stroke='{CARD}' StrokeThickness='3'/></ControlTemplate></Thumb.Template></Thumb></Track.Thumb></Track></Grid></ControlTemplate></Setter.Value></Setter></Style>
<Style TargetType='CheckBox'><Setter Property='Foreground' Value='{TEXT}'/><Setter Property='Margin' Value='0,6'/></Style>
<Style TargetType='TextBox'><Setter Property='Background' Value='{CARD}'/><Setter Property='Foreground' Value='{TEXT}'/><Setter Property='BorderBrush' Value='{LINE}'/><Setter Property='CaretBrush' Value='{TEXT}'/><Setter Property='Padding' Value='6,5'/></Style>
</ResourceDictionary>";

        public static TextBlock Label(string text, double size = 13, bool soft = false, bool bold = false) => new TextBlock
        { Text = text, FontSize = size, Foreground = soft ? Soft : Text, FontWeight = bold ? FontWeights.SemiBold : FontWeights.Normal, TextWrapping = TextWrapping.Wrap, VerticalAlignment = VerticalAlignment.Center };

        public static Border Box(UIElement child) => new Border { Background = Card, BorderBrush = Line, BorderThickness = new Thickness(1), CornerRadius = new CornerRadius(8), Padding = new Thickness(14, 10, 14, 10), Margin = new Thickness(0, 0, 0, 10), Child = child };

        public static UIElement SliderRow(string title, double value, double min, double max, Func<double, string> show, Action<double> set)
        {
            var g = new Grid { Margin = new Thickness(0, 2, 0, 2) };
            foreach (var w in new[] { new GridLength(104), new GridLength(1, GridUnitType.Star), new GridLength(54) }) g.ColumnDefinitions.Add(new ColumnDefinition { Width = w });
            var number = Label(show(value), soft: true); number.HorizontalAlignment = HorizontalAlignment.Right;
            var s = new Slider { Minimum = min, Maximum = max, Value = value, SmallChange = (max - min) / 100, LargeChange = (max - min) / 20, VerticalAlignment = VerticalAlignment.Center };
            System.Windows.Automation.AutomationProperties.SetName(s, title);
            s.ValueChanged += (_, e) => { number.Text = show(e.NewValue); set(e.NewValue); };
            Grid.SetColumn(s, 1); Grid.SetColumn(number, 2);
            g.Children.Add(Label(title)); g.Children.Add(s); g.Children.Add(number);
            return g;
        }

        public static Button Button(string text, Action click) { var b = new Button { Content = text }; b.Click += (_, _) => click(); return b; }

        /// A button that opens a list.
        public static Button Menu(string text, Func<ContextMenu> make)
        {
            var b = new Button { Content = text + "  ▾" };
            b.Click += (_, _) => { var m = make(); m.PlacementTarget = b; m.Placement = System.Windows.Controls.Primitives.PlacementMode.Bottom; m.MaxHeight = 420; m.IsOpen = true; };
            return b;
        }

        public static void Item(this ContextMenu m, string text, Action click, bool check = false)
        { var i = new MenuItem { Header = text.Replace("_", "__"), IsChecked = check }; i.Click += (_, _) => click(); m.Items.Add(i); }

        public static CheckBox Check(string text, bool on, Action<bool> set)
        { var c = new CheckBox { Content = text, IsChecked = on }; c.Click += (_, _) => set(c.IsChecked == true); return c; }

        public static WrapPanel Row(params UIElement[] items) { var p = new WrapPanel(); foreach (var i in items) p.Children.Add(i); return p; }
    }
}
