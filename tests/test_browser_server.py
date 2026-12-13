"""Tests for the browser server (browser/browser_server.py), with a fake Chromium."""

import asyncio
import sys
from pathlib import Path
from unittest.mock import AsyncMock, MagicMock

import pytest
from fastapi import HTTPException

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'browser'))

import browser_server as server  # noqa: E402


@pytest.fixture
def page(monkeypatch):
    """A fake Playwright page, served by a fake global browser."""
    page = AsyncMock()
    page.title.return_value = 'Title'
    monkeypatch.setattr(
        server, 'browser', AsyncMock(new_page=AsyncMock(return_value=page))
    )
    return page


@pytest.fixture
def stealth(monkeypatch):
    stealth = AsyncMock()
    monkeypatch.setattr(server, 'stealth_async', stealth)
    return stealth


def result_link(title, url, snippet=''):
    return AsyncMock(
        inner_text=AsyncMock(return_value=title),
        get_attribute=AsyncMock(return_value=url),
        evaluate=AsyncMock(return_value=snippet),
    )


def call(endpoint, request):
    return asyncio.run(endpoint(request))


def test_health():
    assert server.health() == {'status': 'healthy'}


@pytest.mark.parametrize(
    'endpoint, request_',
    [
        (server.search, server.SearchRequest(query='x')),
        (server.fetch, server.FetchRequest(url='https://example.com')),
        (server.dom, server.DomRequest(url='https://example.com')),
    ],
)
def test_without_browser_returns_503(monkeypatch, endpoint, request_):
    monkeypatch.setattr(server, 'browser', None)

    with pytest.raises(HTTPException) as error:
        call(endpoint, request_)

    assert error.value.status_code == 503


@pytest.mark.parametrize(
    'endpoint, request_, message',
    [
        (server.search, server.SearchRequest(query='x'), 'Search failed'),
        (server.fetch, server.FetchRequest(url='https://example.com'), 'Fetch failed'),
        (server.dom, server.DomRequest(url='https://example.com'), 'DOM fetch failed'),
    ],
)
@pytest.mark.parametrize('close_error', [None, RuntimeError('closed')])
def test_navigation_error_returns_500_and_closes_page(
    page, stealth, endpoint, request_, message, close_error
):
    page.goto.side_effect = TimeoutError('slow')
    page.close.side_effect = close_error

    with pytest.raises(HTTPException) as error:
        call(endpoint, request_)

    assert error.value.status_code == 500
    assert error.value.detail == f'{message}: slow'
    page.close.assert_awaited_once()


def test_search_encodes_query_and_returns_results(page, stealth):
    page.query_selector_all.return_value = [result_link('A', 'https://a', 'about a')]

    response = call(server.search, server.SearchRequest(query='pão & café'))

    assert page.goto.await_args.args[0].endswith('?q=p%C3%A3o+%26+caf%C3%A9')
    assert [r.model_dump() for r in response.results] == [
        {'title': 'A', 'url': 'https://a', 'snippet': 'about a'}
    ]
    stealth.assert_awaited_once_with(page)
    page.close.assert_awaited_once()


def test_search_respects_count_and_skips_bad_results(page, stealth):
    broken = AsyncMock(inner_text=AsyncMock(side_effect=RuntimeError('detached')))
    page.query_selector_all.return_value = [
        broken,
        result_link('no url', None),
        result_link('B', 'https://b', None),
        result_link('beyond count', 'https://c'),
    ]

    response = call(server.search, server.SearchRequest(query='x', count=3))

    assert [(r.title, r.snippet) for r in response.results] == [('B', '')]


def test_fetch_returns_title_and_text(page, stealth):
    page.evaluate.return_value = 'body text'

    response = call(server.fetch, server.FetchRequest(url='https://example.com'))

    assert (response.title, response.content) == ('Title', 'body text')
    page.close.assert_awaited_once()


def test_dom_returns_html_without_stealth_by_default(page, stealth):
    page.content.return_value = '<html></html>'

    response = call(server.dom, server.DomRequest(url='https://example.com'))

    assert (response.title, response.html) == ('Title', '<html></html>')
    stealth.assert_not_awaited()
    page.wait_for_selector.assert_not_awaited()


def test_dom_waits_for_selector_and_applies_stealth(page, stealth):
    page.content.return_value = '<p class="x"></p>'
    request = server.DomRequest(
        url='https://example.com', wait_for='.x', timeout_ms=10, stealth=True
    )

    call(server.dom, request)

    stealth.assert_awaited_once_with(page)
    page.wait_for_selector.assert_awaited_once_with('.x', state='attached', timeout=10)


@pytest.mark.parametrize(
    'existing, expected',
    [('/usr/bin/chromium', '/usr/bin/chromium'), (None, 'chromium')],
)
def test_get_chromium_path(monkeypatch, existing, expected):
    monkeypatch.setattr(server.os.path, 'exists', lambda path: path == existing)

    assert server.get_chromium_path() == expected


@pytest.mark.parametrize('path', ['/usr/bin/chromium', 'chromium'])
def test_lifespan_starts_and_stops_browser(monkeypatch, path):
    playwright = AsyncMock()
    starter = MagicMock(start=AsyncMock(return_value=playwright))
    monkeypatch.setattr(server, 'async_playwright', lambda: starter)
    monkeypatch.setattr(server, 'get_chromium_path', lambda: path)
    monkeypatch.setattr(server, 'browser', None)
    monkeypatch.setattr(server, 'playwright', None)

    async def run():
        async with server.lifespan(server.app):
            assert server.browser is playwright.chromium.launch.return_value

    asyncio.run(run())

    options = playwright.chromium.launch.await_args.kwargs
    assert options.get('executable_path') == (None if path == 'chromium' else path)
    playwright.chromium.launch.return_value.close.assert_awaited_once()
    playwright.stop.assert_awaited_once()
