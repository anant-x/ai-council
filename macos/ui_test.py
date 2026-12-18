import os, tempfile, subprocess, sys
from pathlib import Path
from playwright.sync_api import sync_playwright, expect
with tempfile.TemporaryDirectory() as d:
    p=subprocess.Popen([sys.executable,str(Path(__file__).resolve().parent.parent/'bridge.py'),'serve','--port','0','--no-open'],env={**os.environ,'AI_COUNCIL_HOME':d},stdout=subprocess.PIPE,text=True,stderr=subprocess.PIPE)
    try:
        url=p.stdout.readline().split('AI Council: ')[1].strip()
        with sync_playwright() as w:
            browser=w.chromium.launch(headless=True)
            page=browser.new_page(viewport={'width':1440,'height':960}, device_scale_factor=1, accept_downloads=True)
            errors=[]
            page.on('pageerror',lambda e:errors.append(str(e)))
            page.on('dialog',lambda d:d.accept())
            page.goto(url); expect(page.locator('#engineLabel')).to_have_text('Engine online')
            page.locator('#demo').click(); expect(page.locator('#rosterCount')).to_have_text('3 / 8')
            page.locator('#teamName').fill('Demo council'); page.locator('#teamSave').click()
            expect(page.locator('#teamList')).to_have_value('Demo council')
            page.locator('#start').click(); expect(page.locator('#runState')).to_have_text('Completed',timeout=15000)
            expect(page.locator('#responses .response-card')).to_have_count(3)
            page.get_by_role('button',name='Independent proposal',exact=True).click()
            expect(page.locator('#responses .response-card')).to_have_count(3)
            page.locator('#toDecision').click(); expect(page.locator('.decision-hero')).to_be_visible()
            expect(page.locator('.decision-hero .reference').first).to_be_visible()
            page.locator('.decision-hero .reference').first.click()
            expect(page.locator('.response-card.highlight')).to_be_visible()
            page.locator('#toDecision').click()
            with page.expect_download() as download:
                page.locator('#export').click()
            print('Downloaded',download.value.suggested_filename)
            page.locator('[data-view="history"]').click(); expect(page.locator('#historyList .list-row')).to_have_count(1)
            page.locator('#historyList').get_by_role('button',name='Open',exact=True).click()
            expect(page.locator('#runState')).to_have_text('Completed')
            page.locator('#retry').click()
            expect(page.locator('#liveDetails')).to_contain_text('Retry of',timeout=10000)
            expect(page.locator('#runState')).to_have_text('Completed',timeout=15000)
            page.locator('[data-view="teams"]').click(); expect(page.locator('#teamCards')).to_contain_text('Demo council')
            expect(page.locator('#providerCards .provider-card')).to_have_count(15)
            assert not errors,errors
            print('UI flow passed: team save, demo, comparison, decision references, export, history, retry, provider settings.')
            browser.close()
    finally:
        p.terminate(); p.communicate(timeout=8)
