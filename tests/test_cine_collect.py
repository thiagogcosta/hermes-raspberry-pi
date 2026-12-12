"""Tests for the Cine São Carlos collector (cron/jobs/cine-sao-carlos/collect.py)."""

import importlib.util
from pathlib import Path

import pytest

COLLECT = (
    Path(__file__).resolve().parents[1]
    / 'cron'
    / 'jobs'
    / 'cine-sao-carlos'
    / 'collect.py'
)


@pytest.fixture(scope='module')
def collect():
    spec = importlib.util.spec_from_file_location('collect', COLLECT)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def page(carousel, below, title='Filmes em cartaz'):
    """Build a DOM shaped like the real page: a carousel, then the titled block."""

    def cards(names):
        return ''.join(
            f'<div class="card-movie"><div class="card-content">'
            f'<p class="movie-name"> {n} </p></div></div>'
            for n in names
        )

    return (
        f'<div class="hero">{cards(carousel)}</div>'
        '<div class="product-wrapper">'
        f'<div class="ion-padding"><p class="title-cartaz">{title}</p></div>'
        f'<div><div class="movie-card-section">{cards(below)}</div></div>'
        '</div>'
    )


def test_reads_only_the_block_below_the_title(collect):
    html = page(carousel=['Only in carousel'], below=['Duna', 'Vingadores'])
    assert collect.films_below_title(html) == ['Duna', 'Vingadores']


def test_deduplicates_and_keeps_order(collect):
    html = page(carousel=[], below=['B', 'A', 'B'])
    assert collect.films_below_title(html) == ['B', 'A']


def test_missing_title_raises(collect):
    html = page(carousel=['X'], below=['Y'], title='Em breve')
    with pytest.raises(ValueError, match='Filmes em cartaz'):
        collect.films_below_title(html)


def test_stops_at_the_next_section(collect):
    html = page(carousel=[], below=['A']) + (
        '<div class="product-wrapper"><div class="ion-padding">'
        '<p class="title-cartaz">Em breve</p></div>'
        '<div><p class="movie-name">Soon</p></div></div>'
    )
    assert collect.films_below_title(html) == ['A']


def test_main_prints_date_and_films(collect, tmp_path, monkeypatch, capsys):
    dom = tmp_path / 'dom.html'
    dom.write_text(page(carousel=[], below=['Duna']), encoding='utf-8')
    monkeypatch.setattr('sys.argv', ['collect.py', str(dom)])
    collect.main()
    out = capsys.readouterr().out
    assert out.startswith('DATA: ')
    assert 'FILMES (1):' in out
    assert '- Duna' in out


def test_main_reports_errors_without_crashing(collect, monkeypatch, capsys):
    monkeypatch.setattr('sys.argv', ['collect.py', '/does/not/exist.html'])
    collect.main()
    assert capsys.readouterr().out.startswith('ERRO:')
