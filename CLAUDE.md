# redmine_cf_inheritance

Plugin de Redmine que permite configurar **cadenas de herencia** de custom fields entre clases.

Ejemplo concreto: el custom field "Perfil" existe en Project, Issue y TimeEntry. Al guardar un TimeEntry, si el campo "Perfil" está vacío, el plugin busca su valor subiendo la cadena: TimeEntry → Issue asociado → ancestros del Issue → Project del Issue. El primer valor no-blank encontrado se copia al TimeEntry.

---

## Decisiones de diseño (fuente de verdad)

- **Modelo**: cascada jerárquica. 1 mapping = 1 `field_name` + 1 `chain` de clases.
- **Nombres de campos**: idénticos en toda la chain (sin overrides por clase).
- **Referencia a campos**: por nombre (con cache); `field_id` numérico permitido como override opcional.
- **Clases soportadas en v1**: `TimeEntry`, `Issue`, `Project`.
- **Recursión en Issues**: todos los ancestros hasta la raíz, límite defensivo de 10 niveles.
- **Config storage**: YAML base (`config/cf_inheritance.yml`) + UI de Settings. Merge por la tupla `(field_name, target_class)`: UI gana, flag `disabled` neutraliza chains del YAML.
- **Default `overwrite`**: `false` (respeta valor manual).
- **Default `only_on_create`**: `false` (aplica también en updates).
- **Error handling**: los hooks nunca abortan el save; log con prefijo `[cf_inheritance]`.
- **Patrón de patching**: `prepend` dentro de `Rails.application.config.after_initialize`. NO usar `to_prepare`: en Redmine 6 / Rails 7.2 cuando `init.rb` corre la fase `to_prepare` ya pasó, y en production no se vuelve a disparar (no hay class reloading), por lo que el prepend nunca se aplicaría.

---

## Restricciones técnicas (no negociables)

- Redmine 6.0+, Ruby 3.2+, Rails 7.1+, autoloader Zeitwerk.
- **NO usar**: `File.exists?`, `internal_name`, `unloadable`, `send(:include, ...)`, `Rails.application.config.to_prepare` para prepends del plugin (ver "Patrón de patching" abajo).
- **SÍ usar**: `prepend` dentro de `Rails.application.config.after_initialize`.
- Los custom fields YA EXISTEN; el plugin NO los crea.
- Errores durante un hook NUNCA deben abortar el save del target.

---

## Estructura de archivos

```
redmine_cf_inheritance/
  init.rb
  README.md
  CLAUDE.md                                    # este archivo
  config/
    cf_inheritance.yml                         # chains base + ejemplos comentados
    locales/
      en.yml
      es.yml
  lib/
    cf_inheritance.rb                          # módulo raíz, constantes, logger
    cf_inheritance/
      config.rb                                # carga YAML, lee Setting, merge, validación
      chain.rb                                 # value object inmutable
      resolver.rb                              # field_name → CustomField con cache
      source_walker.rb                         # itera chain, devuelve primer valor no-blank
      inheritor.rb                             # orquestador: aplica una chain a un target
      patches/
        time_entry_patch.rb
        issue_patch.rb
  app/
    controllers/
      cf_inheritance/
        settings_controller.rb                 # endpoint reset a YAML (si hace falta)
    views/
      settings/
        _redmine_cf_inheritance_settings.html.erb
  test/
    test_helper.rb
    unit/
      config_test.rb
      chain_test.rb
      resolver_test.rb
      source_walker_test.rb
      inheritor_test.rb
    integration/
      time_entry_inheritance_test.rb
      issue_inheritance_test.rb
    fixtures/
      cf_inheritance_chains.yml
```

---

## Especificación de componentes

### Chain (value object)

`lib/cf_inheritance/chain.rb`

Usar `Data.define` (Ruby 3.2+) o Struct inmutable.

**Atributos**:

- `field_name` (string, obligatorio). Junto con `target_class` (la primera clase de `chain`) forma la clave única: dos chains pueden compartir `field_name` si tienen distinto target. Esto habilita, por ejemplo, definir simultáneamente `Perfil` con target `TimeEntry` y `Perfil` con target `Issue`, de modo que tanto los TEs como las subtareas hereden el campo al guardarse.
- `chain` (array de strings, obligatorio): clases ordenadas del target al origen más lejano. Ej: `["TimeEntry", "Issue", "Project"]`.
- `overwrite` (bool, default `false`)
- `only_on_create` (bool, default `false`)
- `field_id` (int, opcional): ancla por ID cuando el nombre es ambiguo
- `disabled` (bool, default `false`)
- `source` (symbol, `:yaml` o `:ui`): para mostrar origen en la UI

**Métodos**:

- `target_class` → `chain.first`
- `source_classes` → `chain[1..]`
- `applies_to?(obj)` → `obj.class.name == target_class`
- `valid?` y `validation_errors` → array de strings

**Validaciones**:

- `field_name` presente
- `chain` no vacía
- Todas las clases de `chain` en `SUPPORTED_CLASSES`
- `target_class` válido como target (Project NO puede ser target)
- Fuentes compatibles con el target (ver tabla abajo)

### Chains válidas (target → fuentes posibles)

| Target | Fuentes permitidas |
|---|---|
| `TimeEntry` | `Issue`, `Project` |
| `Issue` | `Issue` (ancestros), `Project` |
| `Project` | ninguna → error de validación |

### Cómo resolver la fuente desde el target

| Salto | Resolución |
|---|---|
| `TimeEntry → Issue` | `target.issue` |
| `TimeEntry → Project` | `target.project` |
| `Issue → Issue` | `target.parent`, recursivo hasta raíz, límite `MAX_ANCESTOR_DEPTH = 10` |
| `Issue → Project` | `target.project` |

---

### Config

`lib/cf_inheritance/config.rb`

**Método público**: `load` → array de `Chain` ya mergeado y filtrado (sin disabled, sin inválidos).

**Internos**:

- `load_yaml` → lee `config/cf_inheritance.yml`
- `load_ui` → lee `Setting.plugin_redmine_cf_inheritance['chains']`
- `merge(yaml_chains, ui_chains)`:
  - Indexa ambas por la tupla `[field_name, target_class]`
  - Para cada tupla: UI gana si existe; si no, YAML
  - Dos chains con el mismo `field_name` pero distinto `target_class` coexisten (no se pisan)
  - `disabled: true` en UI descarta la chain aunque YAML la tenga
- `reset_cache!` invalida el cache en memoria
- Cache en memoria reseteable (clase var `@@cache` o similar)

**Log de warn** al bootear si hay chains inválidas (listar errores).

---

### Resolver

`lib/cf_inheritance/resolver.rb`

**Método**: `lookup(field_name, custom_field_class)` → `CustomField` o `nil`.

- `custom_field_class` es la subclase: `IssueCustomField`, `TimeEntryCustomField`, `ProjectCustomField`.
- Cache hash `[field_name, class] → CustomField`.
- `clear_cache!` para invalidar.

---

### SourceWalker

`lib/cf_inheritance/source_walker.rb`

**Método**: `walk(target, chain)` → `[value, source_object]` o `[nil, nil]`.

**Algoritmo**:

1. Iterar `chain.source_classes` en orden.
2. Para cada clase fuente, resolver el objeto fuente desde target (tabla arriba).
3. Para `Issue → Issue`: loop sobre `parent` hasta `MAX_ANCESTOR_DEPTH`. Si se excede → log warn y parar ese salto.
4. Para cada objeto fuente encontrado, leer el valor del custom field (por `field_id` si está presente, si no por nombre vía Resolver).
5. Primer valor no-blank gana. Devolver `[valor, objeto_fuente]`.
6. Si no se encuentra nada → `[nil, nil]`.

---

### Inheritor

`lib/cf_inheritance/inheritor.rb`

**Método principal**: `apply(target, chain)`

```
1. Si chain.only_on_create && !target.new_record? → skip.
2. Resolver el CustomFieldValue en target.custom_field_values (por field_id o nombre).
   - Si no existe → skip silencioso (el campo no está asociado al proyecto/tracker).
3. Si cfv.value.present? && !chain.overwrite → skip.
4. [valor, source] = SourceWalker.walk(target, chain).
5. Si valor.blank? → skip.
6. cfv.value = valor.
7. Log INFO: "[cf_inheritance] copied '<field>' from <SourceClass>#<id> to <TargetClass>#<id>".
```

**Todo el método envuelto en `rescue => e`** que loguea ERROR y devuelve `nil` (nunca re-raise).

**Método auxiliar**: `apply_all(target)` → itera `Config.load` y aplica cada chain aplicable al target.

---

### Patches

`lib/cf_inheritance/patches/time_entry_patch.rb` y `issue_patch.rb`

Módulos que al ser prepended agregan:

```ruby
before_save :cf_inheritance_apply

def cf_inheritance_apply
  CfInheritance::Inheritor.apply_all(self)
end
```

---

### init.rb

- `Redmine::Plugin.register :redmine_cf_inheritance do ... end`
- `settings default: { 'chains' => [] }, partial: 'settings/redmine_cf_inheritance_settings'`
- `Rails.application.config.after_initialize do ... end` con guard:

```ruby
Rails.application.config.after_initialize do
  unless TimeEntry.include?(CfInheritance::Patches::TimeEntryPatch)
    TimeEntry.prepend(CfInheritance::Patches::TimeEntryPatch)
  end
  unless Issue.include?(CfInheritance::Patches::IssuePatch)
    Issue.prepend(CfInheritance::Patches::IssuePatch)
  end
end
```

**Por qué `after_initialize` y no `to_prepare`**: en Redmine 6 / Rails 7.2 con Zeitwerk, cuando `init.rb` del plugin se evalúa la fase `to_prepare` del boot ya pasó. En development `to_prepare` se vuelve a disparar en cada reload de clases y el prepend termina aplicándose; pero en production, sin class reloading, el bloque registrado nunca corre y el `before_save` jamás se engancha al modelo. `after_initialize` corre una sola vez al final del boot tanto en dev como en prod, con todas las clases del core ya cargadas — ventana correcta para hacer `prepend`. Síntoma del bug si se vuelve a `to_prepare`: `TimeEntry.include?(CfInheritance::Patches::TimeEntryPatch) == false` en consola de production y ningún log `[cf_inheritance]` durante saves.

---

### Módulo raíz

`lib/cf_inheritance.rb`

```ruby
module CfInheritance
  MAX_ANCESTOR_DEPTH = 10
  LOG_PREFIX = '[cf_inheritance]'
  SUPPORTED_CLASSES = %w[TimeEntry Issue Project].freeze

  def self.logger
    # delegate a Rails.logger anteponiendo LOG_PREFIX en cada mensaje
  end
end
```

---

### UI de Settings

`app/views/settings/_redmine_cf_inheritance_settings.html.erb`

**Contenido**:

- Tabla con chains mergeadas. Columnas: `field_name`, chain (pills), `overwrite`, `only_on_create`, origen (YAML/UI), acciones.
- Botón "Agregar chain" → form con:
  - Input text `field_name`
  - Multi-select ordenable para la chain (drag&drop o botones ↑↓)
  - Checkboxes `overwrite`, `only_on_create`
  - Input opcional `field_id`
- Botón "Resetear a YAML" con confirm.
- Vanilla JS (sin jQuery-heavy ni dependencias externas). Aprovechar Stimulus si Redmine 6 lo incluye por defecto.

---

### I18n

Clave raíz: `cf_inheritance`.

Archivos: `config/locales/en.yml`, `config/locales/es.yml`.

Todas las strings visibles (settings, errores de validación, logs) bajo esta raíz.

---

## Tests

### Unit tests

No levantan Redmine completo. Mockean lo mínimo necesario.

- **ChainTest**: creación, validación (todas las invalidaciones descritas arriba), métodos de acceso.
- **ConfigTest**: merge YAML+UI, `disabled`, chains inválidas filtradas, cache reseteable.
- **ResolverTest**: lookup por nombre, cache hit/miss, `clear_cache!`.
- **SourceWalkerTest**: recorrido en orden, límite de ancestros (probar con cadena de 12 issues), prioridad (primer match gana).
- **InheritorTest**: `overwrite=true/false`, `only_on_create=true/false`, skip cuando target no tiene el campo, rescue de excepciones.

### Integration tests

Usan fixtures de Redmine.

- **TimeEntryInheritanceTest**:
  - Crear TE con Issue que tiene Perfil → TE hereda
  - TE con valor manual en Perfil → respetado
  - TE sin Issue (project-level) → hereda de Project si aplica
  - TE con Issue sin Perfil pero Project con Perfil → hereda de Project (fallback)
- **IssueInheritanceTest**:
  - Issue hijo hereda de padre
  - Issue sin padre hereda de Project
  - Cadena de 3 niveles (abuelo → padre → hijo) → hijo hereda de abuelo si padre no tiene

Helpers para crear custom fields y valores en tests — no asumir fixtures globales del core de Redmine.

---

## Criterios de calidad

- `# frozen_string_literal: true` en todos los `.rb`
- Métodos ≤ ~15 líneas; clases ≤ ~100 líneas
- Comentarios en español en código de dominio (donde se nombran "Perfil", "chain", etc.); inglés en código de infraestructura (resolver, cache, etc.)
- Estilo consistente con Redmine core si no hay rubocop configurado
- Log levels:
  - INFO: copia exitosa
  - DEBUG: "no hay valor a copiar" / skip por overwrite=false
  - WARN: límite de ancestros alcanzado, config inválida
  - ERROR: solo para excepciones rescuadas

---

## Migración desde redmine_perfil_autocomplete

El plugin anterior hardcodeaba `ISSUE_CF_ID = 157` y copiaba Perfil de Issue a TimeEntry.

Equivalente en este plugin, en `config/cf_inheritance.yml`:

```yaml
chains:
  - field_name: "Perfil"
    chain: [TimeEntry, Issue]
    overwrite: false
```

O si querés aprovechar la cascada completa:

```yaml
chains:
  - field_name: "Perfil"
    chain: [TimeEntry, Issue, Project]
    overwrite: false
```