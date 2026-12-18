import { createHash, createPrivateKey, sign } from 'node:crypto';
import { setTimeout as delay } from 'node:timers/promises';

const origin = 'https://api.appstoreconnect.apple.com';
const bundleID = 'com.aipeini.tanzhen';
const keyID = required('ASC_KEY_ID');
const issuer = required('ASC_ISSUER_ID');
const groupID = required('TANZHEN_INTERNAL_GROUP_ID');
const testerHash = required('TANZHEN_TESTER_SHA256').toLowerCase();
const key = createPrivateKey(required('ASC_KEY_P8'));
const expectedAudience = process.env.TANZHEN_BUILD_AUDIENCE?.trim() || 'INTERNAL_ONLY';
if (!['INTERNAL_ONLY', 'APP_STORE_ELIGIBLE'].includes(expectedAudience)) {
    throw new Error('Select a valid App Store Connect build audience.');
}

function required(name) {
    const value = process.env[name]?.trim();
    if (!value) throw new Error(`Missing ${name} on the Tanzhen repository.`);
    return value;
}

function jwt() {
    const encode = value => Buffer.from(JSON.stringify(value)).toString('base64url');
    const now = Math.floor(Date.now() / 1000);
    const payload = `${encode({ alg: 'ES256', kid: keyID, typ: 'JWT' })}.${encode({ iss: issuer, iat: now, exp: now + 300, aud: 'appstoreconnect-v1' })}`;
    const signature = sign('sha256', Buffer.from(payload), { key, dsaEncoding: 'ieee-p1363' });
    return `${payload}.${signature.toString('base64url')}`;
}

async function request(path, { query = {}, body } = {}) {
    const url = new URL(path, origin);
    if (url.origin !== origin) throw new Error('Unexpected App Store Connect URL.');
    for (const [key, value] of Object.entries(query)) url.searchParams.set(key, value);
    const attempts = body ? 1 : 5;
    let response;
    for (let attempt = 1; attempt <= attempts; attempt++) {
        try {
            response = await fetch(url, {
                method: body ? 'POST' : 'GET',
                headers: { Authorization: `Bearer ${jwt()}`, 'Content-Type': 'application/json' },
                body: body ? JSON.stringify(body) : undefined,
                signal: AbortSignal.timeout(20_000),
            });
            if (attempt === attempts || (response.status !== 429 && response.status < 500)) break;
            await response.body?.cancel();
        } catch (error) {
            if (attempt === attempts || !(error instanceof TypeError || error.name === 'TimeoutError')) throw error;
        }
        console.log(`Temporary App Store Connect connection issue; retrying (${attempt}/${attempts}).`);
        await delay(attempt * 5_000);
    }
    if (response.status === 204) return {};
    const data = await response.json();
    if (!response.ok) {
        const reason = data.errors?.map(error => error.title).filter(Boolean).join(', ');
        throw new Error(`App Store Connect returned ${response.status}${reason ? ` (${reason})` : ''}.`);
    }
    return data;
}

async function list(path, query) {
    const rows = [];
    let page = await request(path, { query });
    rows.push(...page.data);
    while (page.links?.next) {
        page = await request(page.links.next);
        rows.push(...page.data);
    }
    return rows;
}

const [app] = await list('/v1/apps', { 'filter[bundleId]': bundleID });
if (!app) throw new Error(`The API key cannot access ${bundleID}.`);
const groups = await list(`/v1/apps/${app.id}/betaGroups`);
const group = groups.find(entry => entry.id === groupID && entry.attributes.isInternalGroup);
if (!group) throw new Error('The configured group must be an internal TestFlight group on Tanzhen.');
if (expectedAudience === 'APP_STORE_ELIGIBLE' &&
    groups.some(entry => entry.id !== group.id && entry.attributes.hasAccessToAllBuilds)) {
    throw new Error('Another TestFlight group has automatic access to all builds.');
}
const testers = await list(`/v1/betaGroups/${group.id}/betaTesters`);
const email = testers[0]?.attributes?.email;
if (testers.length !== 1 || typeof email !== 'string' ||
    createHash('sha256').update(email.trim().toLowerCase()).digest('hex') !== testerHash) {
    throw new Error('The internal group must contain the confirmed iPhone tester only.');
}

if (process.argv.includes('--check-group')) {
    console.log('Verified access to Tanzhen and the configured internal TestFlight group.');
} else {
    const version = required('BUILD_NUMBER');
    const deadline = Date.now() + 45 * 60_000;
    const readyStates = new Set(['READY_FOR_BETA_TESTING', 'IN_BETA_TESTING']);
    const stoppedStates = new Set(['EXPIRED', 'MISSING_EXPORT_COMPLIANCE', 'PROCESSING_EXCEPTION']);
    let build;
    let internalState;
    do {
        [build] = await list('/v1/builds', { 'filter[app]': app.id, 'filter[version]': version, 'sort': '-uploadedDate' });
        const state = build?.attributes?.processingState;
        if (build?.attributes?.expired || state === 'FAILED' || state === 'INVALID') {
            throw new Error(`Apple flagged build ${version} as ${state}.`);
        }
        if (state === 'VALID') {
            if (build.attributes.buildAudienceType !== expectedAudience) {
                throw new Error(`Build ${version} audience is ${build.attributes.buildAudienceType}, expected ${expectedAudience}.`);
            }
            const detail = await request(`/v1/builds/${build.id}/buildBetaDetail`);
            internalState = detail.data.attributes.internalBuildState;
            if (stoppedStates.has(internalState)) throw new Error(`Internal testing requires attention: ${internalState}.`);
            if (readyStates.has(internalState)) break;
        }
        console.log(`Build ${version} is ${internalState ?? state ?? 'not visible yet'}.`);
        await delay(25_000);
    } while (Date.now() < deadline);
    if (!readyStates.has(internalState)) throw new Error(`Apple is still processing build ${version} for internal testing.`);

    const relation = `/v1/betaGroups/${group.id}/relationships/builds`;
    if (!(await list(relation)).some(item => item.id === build.id)) {
        await request(relation, { body: { data: [{ type: 'builds', id: build.id }] } });
    }
    if (!(await list(relation)).some(item => item.id === build.id)) {
        throw new Error(`Build ${version} could not be verified in the internal group.`);
    }
    console.log(`Verified ${expectedAudience} build ${version} in the internal TestFlight group.`);
}
