package launch

import (
	"os"
	"slices"

	"ymcensure/internal/ui"
)

// windowProcess — на Mac окно живёт в отдельном процессе той же программы (флаг --window):
// трей и окно не уживаются в одном процессе. Если это он — показываем окно и выходим.
func windowProcess() bool {
	if !slices.Contains(os.Args[1:], "--window") {
		return false
	}
	var rest []string
	for _, a := range os.Args[1:] {
		if a != "--window" {
			rest = append(rest, a)
		}
	}
	ui.RunWindowProcess(rest)
	return true
}

// platformOptions — особенностей запуска на Mac больше нет: обновления — из YMcensure-mac.zip в релизе.
func platformOptions(o *Options) {}
