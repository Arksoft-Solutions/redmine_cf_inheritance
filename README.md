# redmine_cf_inheritance

[![Redmine](https://img.shields.io/badge/Redmine-6.0%2B-d9534f.svg)](https://www.redmine.org/)
[![Ruby](https://img.shields.io/badge/Ruby-3.2%2B-cc342d.svg)](https://www.ruby-lang.org/)
[![Rails](https://img.shields.io/badge/Rails-7.2%2B-cc0000.svg)](https://rubyonrails.org/)
[![License](https://img.shields.io/badge/license-GPL--2.0-blue.svg)](LICENSE)
[![Version](https://img.shields.io/badge/version-1.0.0-green.svg)](https://github.com/Arksoft-Solutions/redmine_cf_inheritance/releases)

Redmine plugin that auto-populates custom field values down configurable inheritance chains. When a TimeEntry, Issue, or sub-issue is saved without a value for a configured field, the plugin walks up the chain (Issue → parent Issue → Project) and copies the first non-blank value it finds.

> [!NOTE]
> This plugin is the successor of the legacy `redmine_perfil_autocomplete` (which had a hardcoded custom field ID and was incompatible with Ruby 3.2+). It generalizes the use case to any custom field, any chain of classes, and any installation, without code changes.

## Table of contents

- [Features](#features)
- [How it works](#how-it-works)
- [Requirements](#requirements)
- [Installation](#installation)
- [Configuration](#configuration)
- [Usage examples](#usage-examples)
- [Important notes](#important-notes)
- [Troubleshooting](#troubleshooting)
- [Migrating from `redmine_perfil_autocomplete`](#migrating-from-redmine_perfil_autocomplete)
- [Development](#development)
- [Roadmap](#roadmap)
- [License](#license)
- [Author](#author)

## Features

- **Hierarchical inheritance chains** — define a chain of classes (e.g. `[TimeEntry, Issue, Project]`) and the plugin will walk up looking for the first non-blank value.
- **Multi-target chains** — same field can have different chains per target class. For example, the field `Profile` can inherit `TimeEntry → Issue → Project` and also `Issue → parent Issue → Project` simultaneously, so subtasks inherit from their parent and time entries inherit from their issue.
- **Two-layer config** — define defaults in `config/cf_inheritance.yml` (versionable), override per installation via the admin UI. UI overrides win on a `(field_name, target_class)` basis.
- **Respects user input by default** — never overwrites a value the user manually entered, unless explicitly configured with `overwrite: true`.
- **Failsafe** — any exception inside the hook is logged at ERROR level but never aborts the save of the underlying record.
- **Ancestor recursion** — for `Issue → Issue` cascading, walks up to 10 ancestors with a configurable safety limit.
- **No side effects on the schema** — the plugin does not create, modify, or remove custom fields. It only copies values into existing ones.

## How it works

When a TimeEntry, Issue, or other supported record is about to be saved (`before_save` hook), the plugin:

1. Looks up the configured chains whose `target_class` matches the record's class.
2. For each matching chain, finds the corresponding `CustomFieldValue` on the record.
3. If the value is already present and `overwrite: false` (the default), skips it.
4. Otherwise, walks the chain in order (`source_classes`) and resolves the source object for each step (e.g. `TimeEntry → Issue` → `record.issue`).
5. Reads the source's custom field value. If non-blank, copies it to the record and stops.
6. If no source has a value, leaves the field empty.

```
                ┌──────────────────────────────────────┐
                │  before_save on TimeEntry / Issue    │
                └────────────────┬─────────────────────┘
                                 │
                                 ▼
                ┌──────────────────────────────────────┐
                │  Config.load: chains for this target │
                └────────────────┬─────────────────────┘
                                 │
                                 ▼
            ┌────────────────────────────────────────────┐
            │  For each chain:                           │
            │   1. Find CFV on target by name (or id)    │
            │   2. If present and !overwrite → skip      │
            │   3. SourceWalker.walk(target, chain)      │
            │      → returns first non-blank value       │
            │   4. Mutate cfv.value = value              │
            └────────────────────────────────────────────┘
```

## Requirements

| Component | Minimum version |
| --- | --- |
| Redmine | 6.0 |
| Ruby | 3.2 |
| Rails | 7.2 (bundled with Redmine 6) |
| Database | PostgreSQL, MySQL, or any DB Redmine supports |

> [!IMPORTANT]
> This plugin uses `Rails.application.config.after_initialize` to apply its model patches (compatible with Zeitwerk autoloader in Rails 7.1+). It will not work in earlier Redmine versions without modification.

## Installation

```bash
cd /path/to/redmine/plugins
git clone https://github.com/Arksoft-Solutions/redmine_cf_inheritance.git
cd ..
chown -R redmine:redmine plugins/redmine_cf_inheritance

# The plugin has no migrations of its own, but this command refreshes
# Redmine's plugin registry. It is idempotent.
sudo -u redmine bundle exec rake redmine:plugins:migrate RAILS_ENV=production

# Restart your Redmine server (Puma, Passenger, etc.)
sudo systemctl restart redmine
```

After restart, the plugin appears under **Administration → Plugins → Custom Field Inheritance**.

## Configuration

Configuration lives in two layers and is merged at runtime.

### Layer 1: YAML defaults (versionable)

`config/cf_inheritance.yml` inside the plugin directory. Use this for chains you want to ship by default with your fork or installation.

```yaml
chains:
  - field_name: "Profile"
    chain: [TimeEntry, Issue, Project]
    overwrite: false

  - field_name: "Profile"
    chain: [Issue, Issue, Project]
    overwrite: false
```

### Layer 2: UI overrides (per-installation)

Go to **Administration → Plugins → Custom Field Inheritance → Configure**. Edit the YAML in the textarea and save. These chains are stored as a Redmine setting and override the YAML file on a `(field_name, target_class)` basis.

> [!TIP]
> The configuration page shows a "merged effective chains" table at the top so you can see exactly which chains are active and where each one comes from (YAML or UI).

### Chain attributes

| Attribute | Type | Default | Description |
| --- | --- | --- | --- |
| `field_name` | string | required | Name of the custom field. Must be identical across all classes in the chain. |
| `chain` | list of class names | required | Ordered list. First element is the target; the rest are the sources to search in priority order. |
| `overwrite` | boolean | `false` | If `true`, the plugin overwrites the target's existing value. |
| `only_on_create` | boolean | `false` | If `true`, only inherits when the target is a new record (ignores updates). |
| `field_id` | integer | `nil` | Disambiguates the target field by ID when name lookup is ambiguous. Sources are always resolved by name. |
| `disabled` | boolean | `false` | Disables the chain without removing it from config. |

### Supported classes

| Target | Allowed sources |
| --- | --- |
| `TimeEntry` | `Issue`, `Project` |
| `Issue` | `Issue` (ancestors), `Project` |
| `Project` | _(not supported as target)_ |

> [!NOTE]
> Uniqueness of chains is on `(field_name, target_class)` — you can have multiple chains for the same field as long as their targets differ. This is what enables both `TimeEntry → Issue → Project` and `Issue → Issue → Project` to coexist for the same field.

## Usage examples

### Example 1: time entries inherit from their issue

```yaml
chains:
  - field_name: "Cost Center"
    chain: [TimeEntry, Issue]
    overwrite: false
```

User logs time on issue #123 (Cost Center = "Engineering"). The time entry is saved with Cost Center = "Engineering" automatically.

### Example 2: full hierarchical cascade

```yaml
chains:
  - field_name: "Profile"
    chain: [TimeEntry, Issue, Project]
    overwrite: false

  - field_name: "Profile"
    chain: [Issue, Issue, Project]
    overwrite: false
```

- A new sub-issue inherits Profile from its parent issue (or the project if the parent has no Profile).
- A time entry inherits Profile from its issue (or the project as fallback).

> [!TIP]
> The two chains are designed to work together: when a sub-issue is created, the `Issue → Issue → Project` chain populates its Profile once. Then any time entry logged against that sub-issue sees a concrete value on the issue and inherits naturally via the `TimeEntry → Issue → Project` chain.

### Example 3: forced overwrite

```yaml
chains:
  - field_name: "Department"
    chain: [TimeEntry, Project]
    overwrite: true
```

The TimeEntry's Department is **always** set to whatever the project has, regardless of what the user entered manually.

## Important notes

> [!IMPORTANT]
> **Required fields and the inheritance hook**
>
> The plugin runs in `before_save`, which executes **after** Redmine's validations. If the target custom field is marked **required**, Redmine will reject the save before the plugin gets a chance to populate the field. To enable automatic inheritance, the destination custom field must be **non-required**.

> [!WARNING]
> **The plugin is not retroactive**
>
> Inheritance only happens at save time. Existing records that were saved before the plugin was installed (or before a chain was configured) will not be backfilled automatically. To trigger inheritance on an existing record, edit and save it; the `before_save` hook will fire.

> [!CAUTION]
> **Custom field must be enabled per project**
>
> If the destination custom field is not enabled for the project containing the record, the plugin silently skips it (because `target.custom_field_values` won't include that CFV). This is by design, but it can be confusing in troubleshooting. Either mark the CF as "for all projects" or enable it explicitly per project.

## Troubleshooting

### The plugin loads but nothing is inherited

Check that the patch is actually applied:

```bash
sudo -u redmine bundle exec rails runner -e production '
  puts "TimeEntry includes patch? #{TimeEntry.include?(CfInheritance::Patches::TimeEntryPatch)}"
  puts "Issue includes patch?     #{Issue.include?(CfInheritance::Patches::IssuePatch)}"
'
```

Both should return `true`. If they return `false`, the patch is not registered. Restart Redmine and re-check.

### Logs show no `[cf_inheritance]` entries during saves

Check that there is at least one chain whose target matches the record being saved:

```bash
sudo -u redmine bundle exec rails runner -e production '
  CfInheritance::Config.load.each do |c|
    puts "#{c.field_name}: target=#{c.target_class}"
  end
'
```

If the list is empty, your YAML is not being parsed correctly. Verify the indentation in the textarea and look at the "merged effective chains" table on the configuration page.

### Inheritance happens but the wrong value is copied

Run the source walker manually to see which source is being matched:

```bash
sudo -u redmine bundle exec rails runner -e production '
  issue = Issue.find(123)
  chain = CfInheritance::Config.load.find { |c| c.target_class == "Issue" }
  value, src = CfInheritance::SourceWalker.walk(issue, chain)
  puts "value=#{value.inspect} from=#{src.class.name}##{src&.id}"
'
```

### Watching live logs

```bash
tail -f /path/to/redmine/log/production.log | grep cf_inheritance
```

Successful copies are logged at INFO level with the format:

```
[cf_inheritance] copied 'FieldName' from SourceClass#42 to TargetClass#117
```

## Migrating from `redmine_perfil_autocomplete`

The legacy plugin hardcoded `ISSUE_CF_ID = 157` and copied the value of the "Perfil" custom field from Issue to TimeEntry only.

To replicate that behavior with this plugin:

```yaml
chains:
  - field_name: "Perfil"
    chain: [TimeEntry, Issue]
    overwrite: false
```

To extend it with the cascading behavior the legacy plugin couldn't provide:

```yaml
chains:
  - field_name: "Perfil"
    chain: [TimeEntry, Issue, Project]
    overwrite: false

  - field_name: "Perfil"
    chain: [Issue, Issue, Project]
    overwrite: false
```

After installing this plugin, you can safely remove the legacy one:

```bash
rm -rf /path/to/redmine/plugins/redmine_perfil_autocomplete
sudo systemctl restart redmine
```

## Development

### Running unit tests

The unit tests are standalone and do not require Redmine. They mock `Rails`, `Setting`, and the `CustomField` subclasses with lightweight in-memory stubs.

```bash
cd plugins/redmine_cf_inheritance
for f in test/unit/*_test.rb; do ruby -Itest "$f"; done
```

Expected: 87 tests, 0 failures.

### Running integration tests

The integration tests require a configured Redmine test database. They are not runnable on installations that only have a `production` database.

```bash
cd /path/to/redmine
sudo -u redmine bundle exec rake redmine:plugins:test \
  NAME=redmine_cf_inheritance RAILS_ENV=test
```

### Project layout

```
redmine_cf_inheritance/
├── init.rb                      # Plugin registration + after_initialize patches
├── config/
│   ├── cf_inheritance.yml       # YAML defaults for chains
│   ├── routes.rb                # Routes for the settings reset endpoint
│   └── locales/                 # i18n (en, es)
├── lib/
│   └── cf_inheritance/
│       ├── chain.rb             # Immutable Chain value object
│       ├── config.rb            # YAML + UI merge, with cache
│       ├── resolver.rb          # field_name → CustomField, cached
│       ├── source_walker.rb     # Walks chain, returns first non-blank
│       ├── inheritor.rb         # Applies a chain to a target
│       └── patches/
│           ├── time_entry_patch.rb
│           └── issue_patch.rb
├── app/
│   ├── controllers/
│   │   └── cf_inheritance/
│   │       └── settings_controller.rb
│   └── views/
│       └── settings/
│           └── _redmine_cf_inheritance_settings.html.erb
└── test/
    ├── test_helper.rb
    ├── unit/
    └── integration/
```

## Roadmap

Possible improvements for future versions:

- **Rich UI form** for chain configuration (drag-and-drop class ordering, multi-select dropdowns) instead of the current YAML textarea.
- **Per-project chain overrides** — allow chains to be enabled/disabled or configured per project.
- **Support for `Version → Issue` inheritance** — let issues inherit field values from their assigned version (release).
- **Better log formatting** — currently the log shows `TimeEntry#` without an id when the record is being saved for the first time (because the id is assigned post-INSERT).
- **Automated CI** — GitHub Actions workflow with a Redmine container for full integration test runs.

## License

This plugin is released under the GNU General Public License v2.0 (the same license as Redmine itself). See [LICENSE](LICENSE) for full text.

## Author

Developed and maintained by **Jorge Rodriguez** at [**Arksoft Solutions**](https://arksoft.ar).

If you find a bug or have a feature request, please [open an issue](https://github.com/Arksoft-Solutions/redmine_cf_inheritance/issues).