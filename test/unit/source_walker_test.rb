# frozen_string_literal: true

require_relative '../test_helper'

# Fakes de modelos Redmine mínimamente funcionales para el walker.
# `.class.name` se redefine como singleton para que matchee la tabla del walker.

class FakeCF
  attr_accessor :id, :name
  def initialize(id:, name:)
    @id = id
    @name = name
  end
end

class FakeIssue
  class << self
    def name; 'Issue'; end
  end
  attr_accessor :id, :parent, :project, :cf_values
  def initialize(id: 1, parent: nil, project: nil, cf_values: {})
    @id = id
    @parent = parent
    @project = project
    @cf_values = cf_values
  end

  def custom_field_value(cf_id)
    @cf_values[cf_id]
  end

  def available_custom_fields
    @cf_values.keys.map { |id| FakeCF.new(id: id, name: "cf#{id}") }
  end
end

class FakeTimeEntry
  class << self
    def name; 'TimeEntry'; end
  end
  attr_accessor :id, :issue, :project, :cf_values
  def initialize(id: 1, issue: nil, project: nil, cf_values: {})
    @id = id
    @issue = issue
    @project = project
    @cf_values = cf_values
  end

  def custom_field_value(cf_id)
    @cf_values[cf_id]
  end

  def available_custom_fields
    @cf_values.keys.map { |id| FakeCF.new(id: id, name: "cf#{id}") }
  end
end

class FakeProject
  class << self
    def name; 'Project'; end
  end
  attr_accessor :id, :cf_values
  def initialize(id: 1, cf_values: {})
    @id = id
    @cf_values = cf_values
  end

  def custom_field_value(cf_id)
    @cf_values[cf_id]
  end
end

class SourceWalkerTest < Minitest::Test
  def setup
    IssueCustomField.reset!
    TimeEntryCustomField.reset!
    ProjectCustomField.reset!
    CfInheritance::Resolver.clear_cache!

    # Registramos los CFs que el Resolver devolverá. IDs arbitrarios pero únicos
    # entre clases para detectar bugs de cruce.
    @issue_cf   = FakeCF.new(id: 101, name: 'Perfil')
    @te_cf      = FakeCF.new(id: 201, name: 'Perfil')
    @project_cf = FakeCF.new(id: 301, name: 'Perfil')
    IssueCustomField.register('Perfil', @issue_cf)
    TimeEntryCustomField.register('Perfil', @te_cf)
    ProjectCustomField.register('Perfil', @project_cf)
  end

  def chain(klasses, field_name: 'Perfil', field_id: nil)
    CfInheritance::Chain.build(
      field_name: field_name, chain: klasses, field_id: field_id
    )
  end

  # ---- TimeEntry → Issue -----------------------------------------------------

  def test_te_hereda_de_issue_con_perfil
    issue = FakeIssue.new(id: 42, cf_values: { 101 => 'Arq' })
    te    = FakeTimeEntry.new(id: 7, issue: issue)

    value, source = CfInheritance::SourceWalker.walk(te, chain(%w[TimeEntry Issue]))

    assert_equal 'Arq', value
    assert_same issue, source
  end

  def test_te_sin_issue_no_rompe_devuelve_nil
    te = FakeTimeEntry.new(issue: nil, project: nil)

    value, source = CfInheritance::SourceWalker.walk(te, chain(%w[TimeEntry Issue]))

    assert_nil value
    assert_nil source
  end

  def test_issue_sin_valor_cae_a_project
    issue = FakeIssue.new(cf_values: {}) # no tiene Perfil
    project = FakeProject.new(cf_values: { 301 => 'ProyectoX' })
    te = FakeTimeEntry.new(issue: issue, project: project)

    value, source = CfInheritance::SourceWalker.walk(te, chain(%w[TimeEntry Issue Project]))

    assert_equal 'ProyectoX', value
    assert_same project, source
  end

  def test_primer_match_gana_no_consulta_fuentes_siguientes
    issue = FakeIssue.new(cf_values: { 101 => 'Arq' })
    project = FakeProject.new(cf_values: { 301 => 'OtroValor' })
    te = FakeTimeEntry.new(issue: issue, project: project)

    value, source = CfInheritance::SourceWalker.walk(te, chain(%w[TimeEntry Issue Project]))

    assert_equal 'Arq', value
    assert_same issue, source
  end

  def test_valor_blank_en_issue_no_cuenta_como_match
    # valor presente pero vacío → se considera ausente, cae a Project.
    issue = FakeIssue.new(cf_values: { 101 => '' })
    project = FakeProject.new(cf_values: { 301 => 'ProyectoX' })
    te = FakeTimeEntry.new(issue: issue, project: project)

    value, source = CfInheritance::SourceWalker.walk(te, chain(%w[TimeEntry Issue Project]))

    assert_equal 'ProyectoX', value
    assert_same project, source
  end

  # ---- TimeEntry → Project directo -------------------------------------------

  def test_te_sin_issue_pero_con_project_hereda_de_project
    project = FakeProject.new(cf_values: { 301 => 'P' })
    te = FakeTimeEntry.new(issue: nil, project: project)

    value, source = CfInheritance::SourceWalker.walk(te, chain(%w[TimeEntry Project]))

    assert_equal 'P', value
    assert_same project, source
  end

  # ---- Issue → Issue (ancestros) --------------------------------------------

  def test_issue_hereda_de_padre
    parent = FakeIssue.new(id: 1, cf_values: { 101 => 'Padre' })
    child  = FakeIssue.new(id: 2, parent: parent)

    value, source = CfInheritance::SourceWalker.walk(child, chain(%w[Issue Issue]))

    assert_equal 'Padre', value
    assert_same parent, source
  end

  def test_issue_hereda_del_abuelo_si_padre_no_tiene_valor
    grand  = FakeIssue.new(id: 1, cf_values: { 101 => 'Abuelo' })
    parent = FakeIssue.new(id: 2, parent: grand,  cf_values: {})
    child  = FakeIssue.new(id: 3, parent: parent, cf_values: {})

    value, source = CfInheritance::SourceWalker.walk(child, chain(%w[Issue Issue]))

    assert_equal 'Abuelo', value
    assert_same grand, source
  end

  def test_sin_ancestros_con_valor_devuelve_nil
    parent = FakeIssue.new(id: 1, cf_values: {})
    child  = FakeIssue.new(id: 2, parent: parent)

    value, _src = CfInheritance::SourceWalker.walk(child, chain(%w[Issue Issue]))
    assert_nil value
  end

  def test_issue_sin_parent_devuelve_nil_silenciosamente
    child = FakeIssue.new(parent: nil)

    value, source = CfInheritance::SourceWalker.walk(child, chain(%w[Issue Issue]))
    assert_nil value
    assert_nil source
  end

  def test_limite_de_ancestros_respeta_max_ancestor_depth
    # Construimos cadena de 12 issues (target + 11 ancestros). Sólo el 12º
    # ancestro (idx 11) tiene el valor → queda más allá del límite → NO se alcanza.
    chain_issues = []
    12.times { |i| chain_issues << FakeIssue.new(id: 100 + i, cf_values: {}) }
    chain_issues.each_with_index { |issue, i| issue.parent = chain_issues[i + 1] }
    chain_issues.last.cf_values = { 101 => 'Demasiado-lejos' }

    log_io = StringIO.new
    with_logger(Logger.new(log_io)) do
      value, _src = CfInheritance::SourceWalker.walk(
        chain_issues.first, chain(%w[Issue Issue])
      )
      assert_nil value
      assert_match(/WARN/, log_io.string)
      assert_match(/límite de ancestros/, log_io.string)
    end
  end

  def test_dentro_del_limite_el_ultimo_ancestor_es_visitado
    # 11 issues: target + 10 ancestros. El 10º ancestro (último permitido)
    # tiene valor → debe encontrarse sin warn.
    chain_issues = []
    11.times { |i| chain_issues << FakeIssue.new(id: 200 + i, cf_values: {}) }
    chain_issues.each_with_index { |issue, i| issue.parent = chain_issues[i + 1] }
    chain_issues.last.cf_values = { 101 => 'Justo' }

    log_io = StringIO.new
    with_logger(Logger.new(log_io)) do
      value, src = CfInheritance::SourceWalker.walk(
        chain_issues.first, chain(%w[Issue Issue])
      )
      assert_equal 'Justo', value
      assert_same chain_issues.last, src
      refute_match(/límite de ancestros/, log_io.string)
    end
  end

  # ---- Issue → Project -------------------------------------------------------

  def test_issue_hereda_de_project_si_no_hay_ancestros_con_valor
    parent = FakeIssue.new(id: 1, cf_values: {})
    project = FakeProject.new(cf_values: { 301 => 'Pr' })
    child = FakeIssue.new(id: 2, parent: parent, project: project)

    value, source = CfInheritance::SourceWalker.walk(child, chain(%w[Issue Issue Project]))

    assert_equal 'Pr', value
    assert_same project, source
  end

  # ---- CF no existe / edge cases --------------------------------------------

  def test_cf_inexistente_en_resolver_no_rompe
    IssueCustomField.reset!
    issue = FakeIssue.new(cf_values: {})
    te = FakeTimeEntry.new(issue: issue)

    value, source = CfInheritance::SourceWalker.walk(te, chain(%w[TimeEntry Issue]))
    assert_nil value
    assert_nil source
  end

  def test_target_nil_devuelve_nil
    value, source = CfInheritance::SourceWalker.walk(nil, chain(%w[TimeEntry Issue]))
    assert_nil value
    assert_nil source
  end

  def test_chain_nil_devuelve_nil
    value, source = CfInheritance::SourceWalker.walk(FakeTimeEntry.new, nil)
    assert_nil value
    assert_nil source
  end

  def test_field_id_en_chain_no_afecta_lookup_de_fuentes
    # field_id en Chain es un override SÓLO del CFV target (lo usa Inheritor).
    # SourceWalker siempre resuelve fuentes por nombre, porque un field_id
    # numérico sólo puede referir a una subclase de CustomField; no puede
    # apuntar al mismo tiempo al CF del target y al CF de la fuente.
    issue = FakeIssue.new(cf_values: { 101 => 'PorNombre' })
    te = FakeTimeEntry.new(issue: issue)

    # Aunque el chain traiga un field_id "falso" (que no existe en el issue),
    # el walker lo ignora y resuelve por nombre igual.
    value, src = CfInheritance::SourceWalker.walk(
      te, chain(%w[TimeEntry Issue], field_id: 99999)
    )
    assert_equal 'PorNombre', value
    assert_same issue, src
  end

  private

  # Swap temporal del logger de Rails para capturar output.
  def with_logger(logger)
    old = Rails.logger
    Rails.logger = logger
    CfInheritance.instance_variable_set(:@logger, nil)
    yield
  ensure
    Rails.logger = old
    CfInheritance.instance_variable_set(:@logger, nil)
  end
end
