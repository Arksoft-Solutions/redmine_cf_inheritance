# frozen_string_literal: true

require_relative '../test_helper'

class ChainTest < Minitest::Test
  # Fabrica attrs válidas; cada test sobreescribe lo que quiere testear.
  def attrs(overrides = {})
    { field_name: 'Perfil', chain: %w[TimeEntry Issue Project] }.merge(overrides)
  end

  def build(overrides = {})
    CfInheritance::Chain.build(attrs(overrides))
  end

  # ---- construcción y defaults -----------------------------------------------

  def test_build_con_atributos_minimos
    c = build
    assert_equal 'Perfil', c.field_name
    assert_equal %w[TimeEntry Issue Project], c.chain
    assert c.valid?
  end

  def test_defaults_de_flags_son_false
    c = build
    refute c.overwrite
    refute c.only_on_create
    refute c.disabled
  end

  def test_default_source_es_yaml
    assert_equal :yaml, build.source
  end

  def test_field_id_default_es_nil
    assert_nil build.field_id
  end

  def test_overrides_explicitos_se_respetan
    c = build(overwrite: true, only_on_create: true, disabled: true,
              field_id: 157, source: :ui)
    assert c.overwrite
    assert c.only_on_create
    assert c.disabled
    assert_equal 157, c.field_id
    assert_equal :ui, c.source
  end

  def test_build_acepta_keys_como_string
    c = CfInheritance::Chain.build('field_name' => 'Perfil', 'chain' => %w[TimeEntry Issue])
    assert c.valid?
    assert_equal 'Perfil', c.field_name
  end

  def test_build_normaliza_nombres_de_clase_a_string
    c = CfInheritance::Chain.build(field_name: 'Perfil', chain: [:TimeEntry, :Issue])
    assert_equal %w[TimeEntry Issue], c.chain
  end

  # ---- inmutabilidad ---------------------------------------------------------

  def test_chain_es_inmutable
    c = build
    # Data.define produce instancias frozen.
    assert_predicate c, :frozen?
  end

  def test_array_chain_no_se_puede_mutar
    c = build
    assert_raises(FrozenError) { c.chain << 'Xxx' }
  end

  # ---- accessors de conveniencia ---------------------------------------------

  def test_target_class_es_el_primero_de_la_chain
    assert_equal 'TimeEntry', build.target_class
  end

  def test_source_classes_son_los_restantes
    assert_equal %w[Issue Project], build.source_classes
  end

  def test_source_classes_vacio_si_chain_tiene_un_solo_elemento
    c = CfInheritance::Chain.build(field_name: 'X', chain: %w[TimeEntry])
    assert_equal [], c.source_classes
  end

  def test_applies_to_matchea_por_class_name
    klass = Class.new { def self.name; 'TimeEntry'; end }
    other = Class.new { def self.name; 'Issue';    end }
    assert build.applies_to?(klass.new)
    refute build.applies_to?(other.new)
  end

  def test_applies_to_con_nil_es_false
    refute build.applies_to?(nil)
  end

  # ---- validaciones ---------------------------------------------------------

  def test_invalida_si_falta_field_name
    c = CfInheritance::Chain.build(chain: %w[TimeEntry Issue])
    refute c.valid?
    assert_match(/field_name/, c.validation_errors.first)
  end

  def test_invalida_si_field_name_es_whitespace
    c = build(field_name: '   ')
    refute c.valid?
    assert_match(/field_name/, c.validation_errors.first)
  end

  def test_invalida_si_chain_esta_vacia
    c = build(chain: [])
    refute c.valid?
    assert(c.validation_errors.any? { |e| e.include?('chain') })
  end

  def test_invalida_si_clase_no_soportada
    c = build(chain: %w[TimeEntry Foo])
    refute c.valid?
    assert_match(/clases no soportadas/, c.validation_errors.first)
    assert_match(/Foo/, c.validation_errors.first)
  end

  def test_invalida_si_target_es_project
    c = build(chain: %w[Project Issue])
    refute c.valid?
    assert_match(/target inválido/, c.validation_errors.first)
  end

  def test_invalida_si_timeentry_aparece_como_fuente_en_target_timeentry
    c = build(chain: %w[TimeEntry TimeEntry])
    refute c.valid?
    assert_match(/fuentes inválidas/, c.validation_errors.first)
  end

  def test_valida_issue_como_fuente_en_target_issue_para_ancestros
    c = CfInheritance::Chain.build(field_name: 'Perfil', chain: %w[Issue Issue])
    assert c.valid?, c.validation_errors.inspect
  end

  def test_valida_chain_issue_project
    c = CfInheritance::Chain.build(field_name: 'Perfil', chain: %w[Issue Project])
    assert c.valid?, c.validation_errors.inspect
  end

  def test_validation_errors_devuelve_array_vacio_si_es_valida
    assert_equal [], build.validation_errors
  end

  def test_validation_errors_corta_en_error_estructural
    # Si falta field_name Y la chain es inválida, sólo vemos el error estructural
    # (no llega a chequear las demás capas). Es una garantía útil para mensajes claros.
    c = CfInheritance::Chain.build(chain: %w[Foo Bar])
    assert_equal 1, c.validation_errors.size
    assert_match(/field_name/, c.validation_errors.first)
  end
end
