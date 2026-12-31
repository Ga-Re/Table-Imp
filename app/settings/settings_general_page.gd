class_name SettingsGeneralPage
extends SettingsPage
## General: language, and what happens when the app starts.


func build() -> void:
	var lang := UI.option(I18n.languages(), App.language(), func(v: Variant) -> void: App.set_language(str(v)))
	lang.name = "Language"
	add_child(SettingsKit.section(tr("Language"), [
		SettingsKit.row(tr("Language"), "", lang, tr("English is built in; other languages are language packages. Rule content from external sources stays in its original language.")),
		SettingsKit.buttons(tr("Language packages"), tr("Load, update and remove further languages."), [UI.button(tr("More languages …"), "globe", func() -> void:
			LanguageDialog.open(self, func() -> void:
				if is_instance_valid(lang):
					UI.option_set_items(lang, I18n.languages(), App.language())))]),
	]))
	add_child(SettingsKit.section(tr("When the app starts"), [
		setting_toggle(tr("Show the start screen"), tr("Off: the view used last opens."), "start_screen", true),
		setting_toggle(tr("Look for new versions"), tr("At most once a day."), AppUpdate.SETTING_AUTO, true),
	]))
	add_child(SettingsKit.section(tr("Introduction"), [
		setting_toggle(tr("Explain new views"), tr("The introduction opens by itself the first time you use a view. ? always brings it back."), Intro.AUTO, true),
		SettingsKit.buttons(tr("From the beginning"), tr("Every view explains itself once more."), [UI.button(tr("Show again"), "rotate-ccw", func() -> void:
			Intro.forget()
			App.toast(tr("Every view explains itself once more."), "success"))]),
	]))
