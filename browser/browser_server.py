#!/usr/bin/env python3
"""
Browser server for Hermes Agent - FastAPI + Playwright with stealth for web search/fetch.

This server provides HTTP endpoints for web search and content fetching using a local
Chromium browser instance. It uses playwright-stealth to bypass bot protections.
"""

import os
from contextlib import asynccontextmanager
from typing import Any
from urllib.parse import quote_plus

import uvicorn
from fastapi import FastAPI, HTTPException

# Playwright imports
from playwright.async_api import async_playwright

# Stealth plugin for bot detection bypass
from playwright_stealth import stealth_async
from pydantic import BaseModel

# Default port from environment
BROWSER_PORT = int(os.environ.get('BROWSER_SERVER_PORT', '5555'))


class SearchRequest(BaseModel):
    """Request body for search endpoint."""

    query: str
    count: int = 10


class FetchRequest(BaseModel):
    """Request body for fetch endpoint."""

    url: str


class DomRequest(BaseModel):
    """Request body for dom endpoint."""

    url: str
    # Optional CSS selector to wait for (client-rendered pages such as Angular/React apps).
    wait_for: str | None = None
    timeout_ms: int = 45000
    # Off by default: the stealth patches break some client-rendered apps (e.g. csingresso.com.br
    # renders an empty page with them). Turn on only for sites that block plain headless browsers.
    stealth: bool = False


class DomResponse(BaseModel):
    """Response body for dom endpoint."""

    title: str
    html: str


class FetchResponse(BaseModel):
    """Response body for fetch endpoint."""

    title: str
    content: str


class SearchResult(BaseModel):
    """Single search result."""

    title: str
    url: str
    snippet: str


class SearchResponse(BaseModel):
    """Response body for search endpoint."""

    results: list[SearchResult]


# Global Playwright browser instance
browser: Any = None
playwright: Any = None


def get_chromium_path() -> str:
    """Find the Chromium binary path on Raspberry Pi."""
    chromium_paths = [
        '/usr/bin/chromium-browser',
        '/usr/bin/chromium',
        '/usr/bin/google-chrome',
    ]
    for path in chromium_paths:
        if os.path.exists(path):
            return path
    # Fallback to Playwright's bundled Chromium
    return 'chromium'


@asynccontextmanager
async def lifespan(app: FastAPI):
    """Manage browser lifecycle."""
    global browser, playwright

    # Async API: this server runs inside uvicorn's asyncio loop (the sync API refuses to).
    playwright = await async_playwright().start()
    chromium_path = get_chromium_path()

    # Detect if using system Chromium or Playwright's bundled version
    if chromium_path != 'chromium':
        browser = await playwright.chromium.launch(
            executable_path=chromium_path,
            headless=True,
            args=[
                '--no-sandbox',
                '--disable-setuid-sandbox',
                '--disable-dev-shm-usage',
                '--disable-accelerated-2d-canvas',
                '--disable-gpu',
                '--window-size=1920,1080',
            ],
        )
    else:
        browser = await playwright.chromium.launch(
            headless=True,
            args=[
                '--no-sandbox',
                '--disable-setuid-sandbox',
                '--disable-dev-shm-usage',
                '--disable-accelerated-2d-canvas',
                '--disable-gpu',
                '--window-size=1920,1080',
            ],
        )

    yield

    if browser:
        await browser.close()
    if playwright:
        await playwright.stop()


app = FastAPI(
    title='Hermes Browser Server',
    lifespan=lifespan,
)


@app.get('/health')
def health() -> dict[str, str]:
    """Health check endpoint."""
    return {'status': 'healthy'}


@app.post('/search', response_model=SearchResponse)
async def search(request: SearchRequest) -> SearchResponse:
    """
    Perform a web search using DuckDuckGo.

    Uses Playwright with stealth to avoid bot detection.
    """
    if not browser:
        raise HTTPException(status_code=503, detail='Browser not initialized')

    page = None
    try:
        page = await browser.new_page()
        # Apply stealth to bypass bot detection
        await stealth_async(page)
        # DuckDuckGo search URL
        search_url = f'https://duckduckgo.com/html/?q={quote_plus(request.query)}'
        await page.goto(search_url, wait_until='networkidle', timeout=30000)

        # Extract search results
        results = []
        result_elements = await page.query_selector_all('a.result__a')

        for element in result_elements[: request.count]:
            try:
                title = await element.inner_text()
                url = await element.get_attribute('href')
                if url:
                    # Get snippet from sibling element
                    snippet_elem = await element.evaluate(
                        "el => el.closest('.result').querySelector('.result__snippet')?.innerText || ''"
                    )
                    results.append(
                        SearchResult(title=title, url=url, snippet=snippet_elem or '')
                    )
            except Exception:
                continue

        await page.close()
        return SearchResponse(results=results)

    except Exception as e:
        if page is not None:
            try:
                await page.close()
            except Exception:
                pass
        raise HTTPException(status_code=500, detail=f'Search failed: {str(e)}') from e


@app.post('/fetch', response_model=FetchResponse)
async def fetch(request: FetchRequest) -> FetchResponse:
    """
    Fetch and extract text content from a URL.

    Uses Playwright to load the page and extract readable content.
    """
    if not browser:
        raise HTTPException(status_code=503, detail='Browser not initialized')

    page = None
    try:
        page = await browser.new_page()
        # Apply stealth to bypass bot detection
        await stealth_async(page)
        await page.goto(request.url, wait_until='networkidle', timeout=30000)

        # Extract page title
        title = await page.title() or ''

        # Extract main text content - try multiple selectors
        content = await page.evaluate(
            """() => {
                // Remove script and style elements
                document.querySelectorAll('script, style').forEach(el => el.remove());

                // Try to get main content
                const main = document.querySelector('main') ||
                             document.querySelector('article') ||
                             document.querySelector('.content') ||
                             document.body;

                return main ? main.innerText : document.body.innerText;
            }"""
        )

        await page.close()
        return FetchResponse(title=title, content=content or '')

    except Exception as e:
        if page is not None:
            try:
                await page.close()
            except Exception:
                pass
        raise HTTPException(status_code=500, detail=f'Fetch failed: {str(e)}') from e


@app.post('/dom', response_model=DomResponse)
async def dom(request: DomRequest) -> DomResponse:
    """
    Return the fully rendered DOM (HTML after JavaScript ran) of a URL.

    Use it for client-rendered sites where the raw HTML is an empty shell. Optionally waits
    for a CSS selector before taking the snapshot.
    """
    if not browser:
        raise HTTPException(status_code=503, detail='Browser not initialized')

    page = None
    try:
        page = await browser.new_page()
        if request.stealth:
            await stealth_async(page)
        await page.goto(
            request.url, wait_until='networkidle', timeout=request.timeout_ms
        )
        if request.wait_for:
            # state="attached": present in the DOM (elements in carousels/hidden panels never become "visible").
            await page.wait_for_selector(
                request.wait_for, state='attached', timeout=request.timeout_ms
            )
            await page.wait_for_timeout(1000)  # let sibling lists finish rendering
        html = await page.content()
        title = await page.title() or ''
        await page.close()
        return DomResponse(title=title, html=html)

    except Exception as e:
        if page is not None:
            try:
                await page.close()
            except Exception:
                pass
        raise HTTPException(
            status_code=500, detail=f'DOM fetch failed: {str(e)}'
        ) from e


if __name__ == '__main__':
    uvicorn.run(app, host='0.0.0.0', port=BROWSER_PORT)
