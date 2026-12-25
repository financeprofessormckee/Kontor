extends Node

# The default font lacks a few symbols the screens use. On a desktop Godot borrows them from
# the system's fonts, but a web build has none, so they would show as empty boxes.
# symbols.res is a subset of DejaVu Sans; see LICENSE-DejaVu.txt.
const SYMBOLS: FontFile = preload("res://fonts/symbols.res")


func _init() -> void:
	var fallbacks: Array[Font] = [SYMBOLS]
	ThemeDB.fallback_font.fallbacks = fallbacks
