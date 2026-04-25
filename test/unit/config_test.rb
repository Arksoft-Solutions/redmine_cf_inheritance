# frozen_string_literal: true

require_relative '../test_helper'
require 'tmpdir'
require 'fileutils'

class ConfigTest < Minitest::Test
  def setup
    @tmp = Dir.mktmpdir('cf_inheritance_cfg')
    @yaml_path = File.join(@tmp, 'cf_inheritance.yml')
    CfInheritance::Config.reset_for_tests!
    CfInheritance::Config.yaml_path = @yaml_path
    Setting.plugin_redmine_cf_inheritance = nil
  end

  def teardown
    FileUtils.remove_entry(@tmp) if @tmp && Dir.exist?(@tmp)
    CfInheritance::Config.reset_for_tests!
    Setting.plugin_redmine_cf_inheritance = nil
  end

  def write_yaml(data)
    File.write(@yaml_path, data.to_yaml)
  end

  # ---- YAML source ----------------------------------------------------------

  def test_load_sin_yaml_ni_ui_devuelve_vacio
    assert_equal [], CfInheritance::Config.load
  end

  def test_load_desde_yaml
    write_yaml('chains' => [
                 { 'field_name' => 'Perfil', 'chain' => %w[TimeEntry Issue] }
               ])

    chains = CfInheritance::Config.load

    assert_equal 1, chains.size
    assert_equal 'Perfil', chains.first.field_name
    assert_equal :yaml, chains.first.source
  end

  def test_yaml_inexistente_no_rompe
    CfInheritance::Config.yaml_path = '/ruta/que/no/existe.yml'
    assert_equal [], CfInheritance::Config.load
  end

  def test_yaml_vacio_no_rompe
    File.write(@yaml_path, '')
    assert_equal [], CfInheritance::Config.load
  end

  def test_yaml_con_chains_nil_no_rompe
    File.write(@yaml_path, "chains:\n")
    assert_equal [], CfInheritance::Config.load
  end

  # ---- UI source ------------------------------------------------------------

  def test_load_desde_ui_via_setting
    Setting.plugin_redmine_cf_inheritance = {
      'chains' => [{ 'field_name' => 'Perfil', 'chain' => %w[TimeEntry Issue] }]
    }

    chains = CfInheritance::Config.load

    assert_equal 1, chains.size
    assert_equal :ui, chains.first.source
  end

  def test_ui_source_override_tiene_prioridad_sobre_setting
    Setting.plugin_redmine_cf_inheritance = {
      'chains' => [{ 'field_name' => 'Desde-Setting', 'chain' => %w[TimeEntry Issue] }]
    }
    CfInheritance::Config.ui_source_override = {
      'chains' => [{ 'field_name' => 'Desde-Override', 'chain' => %w[TimeEntry Issue] }]
    }

    chains = CfInheritance::Config.load
    assert_equal 'Desde-Override', chains.first.field_name
  end

  # ---- chains_yaml (textarea UI) --------------------------------------------

  def test_load_desde_chains_yaml_raw
    yaml = <<~YAML
      chains:
        - field_name: "Perfil"
          chain: [TimeEntry, Issue]
          overwrite: true
    YAML

    Setting.plugin_redmine_cf_inheritance = { 'chains_yaml' => yaml }

    chains = CfInheritance::Config.load
    assert_equal 1, chains.size
    assert_equal 'Perfil', chains.first.field_name
    assert chains.first.overwrite
    assert_equal :ui, chains.first.source
  end

  def test_chains_yaml_vacio_cae_a_formato_estructurado
    Setting.plugin_redmine_cf_inheritance = {
      'chains_yaml' => '',
      'chains'      => [{ 'field_name' => 'Perfil', 'chain' => %w[TimeEntry Issue] }]
    }

    chains = CfInheritance::Config.load
    assert_equal 'Perfil', chains.first.field_name
  end

  def test_chains_yaml_con_item_no_hash_loguea_warning_y_devuelve_vacio
    # El YAML es sintácticamente válido pero el único item de `chains:` es un
    # scalar, no un Hash. parse_chains lo convierte en hash vacío → Chain.build
    # produce una chain estructuralmente inválida → build_chains la loguea WARN
    # vía warn_invalid y la filtra del resultado.
    log_io = StringIO.new
    Rails.logger = Logger.new(log_io)
    CfInheritance.instance_variable_set(:@logger, nil)

    # 42 es un scalar integer — no es Hash. parse_chains lo convierte en {},
    # Chain.build produce una chain inválida. Input determinístico: no depende
    # de cómo Psych interprete edge cases de strings con múltiples `:`.
    Setting.plugin_redmine_cf_inheritance = { 'chains_yaml' => "chains:\n  - 42" }

    assert_equal [], CfInheritance::Config.load
    assert_match(/WARN/, log_io.string)
    assert_match(/chain inválida/, log_io.string)
  ensure
    Rails.logger = Logger.new(StringIO.new)
    CfInheritance.instance_variable_set(:@logger, nil)
  end

  # ---- Merge semantics ------------------------------------------------------

  def test_ui_pisa_yaml_por_field_name_y_target_class
    write_yaml('chains' => [
                 { 'field_name' => 'Perfil', 'chain' => %w[TimeEntry Issue] }
               ])
    CfInheritance::Config.ui_source_override = {
      'chains' => [
        { 'field_name' => 'Perfil', 'chain' => %w[TimeEntry Issue Project], 'overwrite' => true }
      ]
    }

    chains = CfInheritance::Config.load
    assert_equal 1, chains.size
    chain = chains.first
    assert_equal %w[TimeEntry Issue Project], chain.chain
    assert chain.overwrite
    assert_equal :ui, chain.source
  end

  def test_dos_chains_con_mismo_field_name_distinto_target_coexisten
    # Caso real: queremos que tanto los TEs como las subtareas hereden Perfil.
    # La clave de merge es (field_name, target_class), así que no se pisan.
    write_yaml('chains' => [
                 { 'field_name' => 'Perfil', 'chain' => %w[TimeEntry Issue Project] },
                 { 'field_name' => 'Perfil', 'chain' => %w[Issue Issue Project] }
               ])

    chains = CfInheritance::Config.load
    assert_equal 2, chains.size

    targets = chains.map(&:target_class).sort
    assert_equal %w[Issue TimeEntry], targets
    assert chains.all? { |c| c.field_name == 'Perfil' }
  end

  def test_ui_pisa_yaml_por_tupla_pero_no_afecta_otra_chain_con_mismo_field_name
    # YAML define dos chains para "Perfil" (una por target). UI redefine sólo
    # la del target TimeEntry. La de target Issue debe seguir viniendo de YAML.
    write_yaml('chains' => [
                 { 'field_name' => 'Perfil', 'chain' => %w[TimeEntry Issue] },
                 { 'field_name' => 'Perfil', 'chain' => %w[Issue Issue Project] }
               ])
    CfInheritance::Config.ui_source_override = {
      'chains' => [
        { 'field_name' => 'Perfil', 'chain' => %w[TimeEntry Issue Project], 'overwrite' => true }
      ]
    }

    chains = CfInheritance::Config.load
    assert_equal 2, chains.size

    by_target = chains.group_by(&:target_class).transform_values(&:first)
    assert_equal %w[TimeEntry Issue Project], by_target['TimeEntry'].chain
    assert by_target['TimeEntry'].overwrite
    assert_equal :ui, by_target['TimeEntry'].source

    assert_equal %w[Issue Issue Project], by_target['Issue'].chain
    assert_equal :yaml, by_target['Issue'].source
  end

  def test_yaml_y_ui_con_field_names_distintos_se_suman
    write_yaml('chains' => [
                 { 'field_name' => 'A', 'chain' => %w[TimeEntry Issue] }
               ])
    CfInheritance::Config.ui_source_override = {
      'chains' => [{ 'field_name' => 'B', 'chain' => %w[Issue Project] }]
    }

    names = CfInheritance::Config.load.map(&:field_name).sort
    assert_equal %w[A B], names
  end

  def test_disabled_en_ui_neutraliza_aunque_yaml_la_tenga
    write_yaml('chains' => [
                 { 'field_name' => 'Perfil', 'chain' => %w[TimeEntry Issue] }
               ])
    CfInheritance::Config.ui_source_override = {
      'chains' => [
        { 'field_name' => 'Perfil', 'chain' => %w[TimeEntry Issue], 'disabled' => true }
      ]
    }

    assert_equal [], CfInheritance::Config.load
  end

  def test_disabled_en_yaml_tambien_se_filtra
    write_yaml('chains' => [
                 { 'field_name' => 'X', 'chain' => %w[TimeEntry Issue], 'disabled' => true },
                 { 'field_name' => 'Y', 'chain' => %w[TimeEntry Issue] }
               ])

    names = CfInheritance::Config.load.map(&:field_name)
    assert_equal %w[Y], names
  end

  # ---- Validation filtering -------------------------------------------------

  def test_chains_invalidas_se_filtran
    write_yaml('chains' => [
                 { 'field_name' => 'Valid', 'chain' => %w[TimeEntry Issue] },
                 { 'field_name' => '',      'chain' => %w[TimeEntry Issue] },
                 { 'field_name' => 'Bad1',  'chain' => [] },
                 { 'field_name' => 'Bad2',  'chain' => %w[Project Issue] }
               ])

    chains = CfInheritance::Config.load
    assert_equal %w[Valid], chains.map(&:field_name)
  end

  def test_chains_invalidas_se_loguean_warn
    log = StringIO.new
    Rails.logger = Logger.new(log)

    write_yaml('chains' => [
                 { 'field_name' => 'Bad', 'chain' => %w[Project Issue] }
               ])

    CfInheritance::Config.load
    assert_match(/WARN/, log.string)
    assert_match(/chain inválida/, log.string)
    assert_match(/Bad/, log.string)
  ensure
    Rails.logger = Logger.new(StringIO.new)
    # Reset el logger del plugin para que tome el nuevo en próximos tests.
    CfInheritance.instance_variable_set(:@logger, nil)
  end

  # ---- Cache ---------------------------------------------------------------

  def test_load_es_cacheado
    write_yaml('chains' => [
                 { 'field_name' => 'A', 'chain' => %w[TimeEntry Issue] }
               ])
    first = CfInheritance::Config.load
    second = CfInheritance::Config.load
    assert_same first, second
  end

  def test_reset_cache_recarga_yaml
    write_yaml('chains' => [
                 { 'field_name' => 'A', 'chain' => %w[TimeEntry Issue] }
               ])
    CfInheritance::Config.load

    write_yaml('chains' => [
                 { 'field_name' => 'B', 'chain' => %w[TimeEntry Issue] }
               ])

    # Sin reset, sigue cacheando.
    assert_equal %w[A], CfInheritance::Config.load.map(&:field_name)

    CfInheritance::Config.reset_cache!
    assert_equal %w[B], CfInheritance::Config.load.map(&:field_name)
  end
end
