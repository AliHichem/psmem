// Package ui renders a Report as a lipgloss table, with a plain fallback when
// output is not a color terminal.
package ui

import (
	"fmt"
	"math"
	"strconv"
	"strings"
	"unicode/utf8"

	"github.com/charmbracelet/lipgloss"
	"github.com/charmbracelet/lipgloss/table"
	"github.com/hikemu/psmem/implementations/go/internal/collect"
)

const (
	nameCap    = 32 // longest program name shown before truncation
	barMin     = 10
	barMax     = 60
	colCount   = 5
	cellPad    = 2  // one space each side of every cell
	borderCols = 6  // vertical rules for 5 columns, drawn only when pretty
	fallbackW  = 80 // used when the width is unknown
	pctW       = 6  // widest percent cell, "100.0%"
)

var (
	colGood = lipgloss.Color("2") // green
	colWarn = lipgloss.Color("3") // yellow
	colBad  = lipgloss.Color("1") // red
	colMute = lipgloss.Color("8") // bright black
)

// Options controls one rendering.
type Options struct {
	Top    int  // rows to show; <= 0 means all
	Width  int  // terminal columns; <= 0 falls back to 80
	Pretty bool // color and borders; false yields a plain, border-free layout
}

// Render returns the full report: a title row above the program table.
func Render(rep collect.Report, opt Options) string {
	if opt.Width <= 0 {
		opt.Width = fallbackW
	}
	shown := rep.Top(opt.Top)
	title := titleText(len(rep.Programs), rep.UsedKB, rep.TotalKB)

	nameW, procsW, memW := len("PROGRAM"), len("PROCS"), len("MEMORY")
	for _, p := range shown {
		nameW = max(nameW, min(utf8.RuneCountInString(p.Name), nameCap))
		procsW = max(procsW, len(strconv.Itoa(p.Procs)))
		memW = max(memW, len(FormatKB(p.PSSKB)))
	}
	fixed := nameW + procsW + memW + pctW + colCount*cellPad
	if opt.Pretty {
		fixed += borderCols
	}
	barW := min(max(opt.Width-fixed, barMin), barMax)

	rows := make([][]string, 0, len(shown))
	var maxPSS int64
	for _, p := range shown {
		maxPSS = max(maxPSS, p.PSSKB)
	}
	maxPSS = max(maxPSS, 1)
	// Largest first in the scan; the table lists smallest first, largest last.
	for i := len(shown) - 1; i >= 0; i-- {
		p := shown[i]
		share := rep.Share(p)
		c := shareColor(share)
		rows = append(rows, []string{
			truncate(p.Name, nameW),
			strconv.Itoa(p.Procs),
			FormatKB(p.PSSKB),
			bar(p.PSSKB, maxPSS, barW, c, opt.Pretty),
			paint(fmt.Sprintf("%5.1f%%", share), c, opt.Pretty),
		})
	}

	t := table.New().
		Headers("PROGRAM", "PROCS", "MEMORY", "SHARE", "USE%").
		Rows(rows...).
		StyleFunc(styler(opt.Pretty))
	applyBorders(t, opt.Pretty)
	body := t.String()

	if !opt.Pretty {
		return title + "\n" + body
	}
	titleBox := table.New().Row(title).StyleFunc(titleStyler())
	applyBorders(titleBox, true)
	titleBox.Width(lipgloss.Width(body))
	return lipgloss.JoinVertical(lipgloss.Left, titleBox.String(), body)
}

// Footer returns the skipped-process note, or "" when nothing was skipped.
func Footer(rep collect.Report) string {
	if rep.Skipped == 0 {
		return ""
	}
	return fmt.Sprintf("note: skipped %d process(es) that vanished or were unreadable; run as root for full results", rep.Skipped)
}

func titleText(n int, used, total int64) string {
	noun := "programs"
	if n == 1 {
		noun = "program"
	}
	return fmt.Sprintf("%d %s · %s used · %s total", n, noun, FormatKB(used), FormatKB(total))
}

func styler(pretty bool) table.StyleFunc {
	return func(row, col int) lipgloss.Style {
		st := lipgloss.NewStyle().Padding(0, 1)
		if col == 1 || col == 2 || col == 4 {
			st = st.Align(lipgloss.Right)
		}
		if row == table.HeaderRow {
			st = st.Bold(pretty)
			if pretty {
				st = st.Foreground(colMute)
			}
		}
		return st
	}
}

func titleStyler() table.StyleFunc {
	return func(row, col int) lipgloss.Style {
		return lipgloss.NewStyle().Padding(0, 1).Bold(true)
	}
}

// applyBorders draws rounded rules in pretty mode and none otherwise.
func applyBorders(t *table.Table, pretty bool) {
	if pretty {
		t.Border(lipgloss.RoundedBorder()).BorderStyle(lipgloss.NewStyle().Foreground(colMute))
		return
	}
	t.Border(lipgloss.HiddenBorder()).BorderTop(false).BorderBottom(false).
		BorderLeft(false).BorderRight(false).BorderColumn(false).BorderHeader(false)
}

// bar draws a block bar whose length is relative to maxPSS.
func bar(pss, maxPSS int64, width int, c lipgloss.Color, pretty bool) string {
	filled := int(math.Round(float64(pss) / float64(maxPSS) * float64(width)))
	if pss > 0 && filled == 0 {
		filled = 1
	}
	filled = min(filled, width)
	if !pretty {
		return strings.Repeat("#", filled) + strings.Repeat(" ", width-filled)
	}
	return paint(strings.Repeat("█", filled), c, true) +
		paint(strings.Repeat("░", width-filled), colMute, true)
}

// shareColor maps a percentage to green (<10), yellow (10-25) or red (>25).
func shareColor(pct float64) lipgloss.Color {
	switch {
	case pct < 10:
		return colGood
	case pct <= 25:
		return colWarn
	default:
		return colBad
	}
}

func paint(s string, c lipgloss.Color, pretty bool) string {
	if !pretty {
		return s
	}
	return lipgloss.NewStyle().Foreground(c).Render(s)
}

func truncate(s string, w int) string {
	if utf8.RuneCountInString(s) <= w {
		return s
	}
	r := []rune(s)
	return string(r[:w-1]) + "…"
}

// FormatKB renders a kB count with binary units, e.g. "512.0 KiB", "1.5 GiB".
func FormatKB(kb int64) string {
	switch {
	case kb < 1024:
		return fmt.Sprintf("%d KiB", kb)
	case kb < 1024*1024:
		return fmt.Sprintf("%.1f MiB", float64(kb)/1024)
	default:
		return fmt.Sprintf("%.2f GiB", float64(kb)/(1024*1024))
	}
}
