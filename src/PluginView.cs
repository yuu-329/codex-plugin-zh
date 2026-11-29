using System;
using System.Collections.Generic;
using System.Globalization;
using System.Text.RegularExpressions;
using System.Windows;
using System.Windows.Automation;

public sealed class CatalogRow
{
    public string Title { get; private set; }
    public string Description { get; private set; }

    public CatalogRow(string title, string description)
    {
        Title = title;
        Description = description;
    }
}

public sealed class PluginView
{
    private static readonly Condition Search = Named(ControlType.Edit, "搜索插件");
    private static readonly Condition Breadcrumb = Named(ControlType.Group, "面包屑导航");
    private static readonly Condition CatalogLink = Named(ControlType.Hyperlink, "插件");
    private static readonly Condition Text = Typed(ControlType.Text);
    private static readonly Condition LinksAndText = new OrCondition(Typed(ControlType.Hyperlink), Text);
    private static readonly Condition ViewAnchor = new OrCondition(Search, Breadcrumb);
    private static readonly Regex Latin = new Regex("[a-zA-Z]");

    public AutomationElement Anchor { get; private set; }
    public string Title { get; private set; }
    public bool IsCatalog { get; private set; }
    private AutomationElement viewport;

    private PluginView(AutomationElement anchor, string title, bool catalog)
    {
        Anchor = anchor;
        Title = title;
        IsCatalog = catalog;
    }

    private static Condition Typed(ControlType type)
    {
        return new PropertyCondition(AutomationElement.ControlTypeProperty, type);
    }

    private static Condition Named(ControlType type, string name)
    {
        return new AndCondition(Typed(type), new PropertyCondition(AutomationElement.NameProperty, name));
    }

    public static PluginView Find(AutomationElement window)
    {
        var anchor = window.FindFirst(TreeScope.Descendants, ViewAnchor);
        if (anchor == null) return null;
        if (anchor.Current.ControlType == ControlType.Edit)
            return new PluginView(anchor, "插件目录", true);
        if (anchor.FindFirst(TreeScope.Descendants, CatalogLink) != null)
        {
            var names = anchor.FindAll(TreeScope.Descendants, Text);
            for (int i = names.Count - 1; i >= 0; i--)
            {
                string title = names[i].Current.Name;
                if (!String.IsNullOrWhiteSpace(title) && title != "插件")
                    return new PluginView(anchor, title, false);
            }
        }
        var search = window.FindFirst(TreeScope.Descendants, Search);
        return search == null ? null : new PluginView(search, "插件目录", true);
    }

    private AutomationElement CatalogViewport()
    {
        if (viewport != null) return viewport;
        var walker = TreeWalker.RawViewWalker;
        var element = Anchor;
        for (int depth = 0; element != null && depth < 8; depth++)
        {
            string css = element.Current.ClassName;
            if (css.Contains("overflow-y-auto") || css.Contains("overflow-y-scroll"))
                return viewport = element;
            element = walker.GetParent(element);
        }
        return null;
    }

    public string SnapshotKey()
    {
        if (!IsCatalog) return "detail/" + Title;
        var grid = CatalogViewport();
        if (grid == null) return "catalog/loading";
        object pattern;
        string query = Anchor.TryGetCurrentPattern(ValuePattern.Pattern, out pattern) ?
            ((ValuePattern)pattern).Current.Value : "";
        double scroll = grid.TryGetCurrentPattern(ScrollPattern.Pattern, out pattern) ?
            ((ScrollPattern)pattern).Current.VerticalScrollPercent : -1;
        return String.Format(CultureInfo.InvariantCulture, "catalog/{0}/{1}/{2}", query, scroll,
            grid.Current.BoundingRectangle.Size);
    }

    public List<CatalogRow> ReadCatalog()
    {
        var grid = CatalogViewport();
        return grid == null ? new List<CatalogRow>() : ReadVisibleCards(grid);
    }

    private static List<CatalogRow> ReadVisibleCards(AutomationElement viewport)
    {
        var result = new List<CatalogRow>();
        Rect visible = viewport.Current.BoundingRectangle;
        var request = new CacheRequest { AutomationElementMode = AutomationElementMode.None };
        request.Add(AutomationElement.NameProperty);
        request.Add(AutomationElement.ControlTypeProperty);
        request.Add(AutomationElement.BoundingRectangleProperty);
        using (request.Activate())
        {
            string title = null;
            bool sawCardTitle = false;
            Rect card = Rect.Empty;
            foreach (AutomationElement element in viewport.FindAll(TreeScope.Descendants, LinksAndText))
            {
                var item = element.Cached;
                Rect rect = item.BoundingRectangle;
                if (item.ControlType == ControlType.Hyperlink)
                {
                    title = item.Name;
                    card = rect;
                    sawCardTitle = false;
                    if (!visible.IntersectsWith(rect)) title = null;
                    continue;
                }
                if (title == null || !card.IntersectsWith(rect)) continue;
                string text = item.Name;
                if (String.IsNullOrWhiteSpace(text)) continue;
                if (text == title) { sawCardTitle = true; continue; }
                if (!sawCardTitle || !Latin.IsMatch(text)) continue;
                int divider = text.IndexOf(" • ", StringComparison.Ordinal);
                if (divider >= 0) text = text.Substring(divider + 3);
                result.Add(new CatalogRow(title, text.Trim()));
                title = null;
            }
        }
        return result;
    }
}
