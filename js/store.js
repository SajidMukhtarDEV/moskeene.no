/**
 * STORE.JS - Moskeene.no
 * Sentral dataflyt og datalager (Single Source of Truth)
 * Håndterer innlasting, caching, lagring og kryss-side synkronisering.
 */

const MoskeStore = {
    _cache: null,
    _upubCache: null,
    _listeners: [],

    // Finner riktig relativ bane til data-mappen uavhengig av hvilken underside man er på
    getDataPath(filename) {
        const inSubdir = window.location.pathname.includes('/min-moske/') || window.location.pathname.includes('/moskesjekk/');
        const prefix = inSubdir ? '../data/' : 'data/';
        return prefix + filename;
    },

    // Validerer at et moskéregister-objekt faktisk har minst én moské i fylker
    _harGyldigeFylker(obj) {
        if (!obj || typeof obj !== 'object' || !obj.fylker || typeof obj.fylker !== 'object') return false;
        return Object.values(obj.fylker).some(liste => Array.isArray(liste) && liste.length > 0);
    },

    // Laster inn publiserte moskeer (validert localStorage -> JSON-fil -> lokal JS-fallback for Chrome file://)
    async loadPubliserte() {
        if (this._cache && this._harGyldigeFylker(this._cache)) return this._cache;

        try {
            const lokal = localStorage.getItem('moskeene_publisert_cache');
            if (lokal && !lokal.includes('Ã')) {
                const parsed = JSON.parse(lokal);
                if (this._harGyldigeFylker(parsed)) {
                    this._cache = parsed;
                    return this._cache;
                } else {
                    localStorage.removeItem('moskeene_publisert_cache');
                }
            } else if (lokal && lokal.includes('Ã')) {
                localStorage.removeItem('moskeene_publisert_cache');
            }
        } catch (e) {
            console.warn("Kunne ikke lese fra localStorage cache:", e);
            try { localStorage.removeItem('moskeene_publisert_cache'); } catch (_) {}
        }

        try {
            let res = await fetch(this.getDataPath('publisert-moskeer.json'));
            if (!res.ok) {
                const fallbackPath = window.location.pathname.includes('/moskesjekk/') ? 'publisert-moskeer.json' : 'moskesjekk/publisert-moskeer.json';
                res = await fetch(fallbackPath);
            }
            const data = await res.json();
            if (this._harGyldigeFylker(data)) {
                this._cache = data;
                return this._cache;
            }
        } catch (err) {
            console.warn("Fetch av publisert-moskeer.json feilet (vanlig ved lokal file:// i Chrome), bruker JS-fallback:", err);
        }

        if (window.PUBLISERTE_MOSKEER_DATA && this._harGyldigeFylker(window.PUBLISERTE_MOSKEER_DATA)) {
            this._cache = JSON.parse(JSON.stringify(window.PUBLISERTE_MOSKEER_DATA));
            return this._cache;
        }

        throw new Error("Kunne ikke laste publiserte moskeer verken fra JSON eller JS-fallback.");
    },

    // Laster inn råregisteret over alle 266 moskeer fra Brreg (JSON-fil -> lokal JS-fallback for Chrome file://)
    async loadUpubliserte() {
        if (this._upubCache && this._harGyldigeFylker(this._upubCache)) return this._upubCache;

        try {
            let res = await fetch(this.getDataPath('upublisert-moskeer.json'));
            if (!res.ok) {
                const fallbackPath = window.location.pathname.includes('/moskesjekk/') ? 'upublisert-moskeer.json' : 'moskesjekk/upublisert-moskeer.json';
                res = await fetch(fallbackPath);
            }
            const data = await res.json();
            if (this._harGyldigeFylker(data)) {
                this._upubCache = data;
                return this._upubCache;
            }
        } catch (err) {
            console.warn("Fetch av upublisert-moskeer.json feilet (vanlig ved lokal file:// i Chrome), bruker JS-fallback:", err);
        }

        if (window.UPUBLISERTE_MOSKEER_DATA && this._harGyldigeFylker(window.UPUBLISERTE_MOSKEER_DATA)) {
            this._upubCache = JSON.parse(JSON.stringify(window.UPUBLISERTE_MOSKEER_DATA));
            return this._upubCache;
        }

        throw new Error("Kunne ikke laste upubliserte moskeer verken fra JSON eller JS-fallback.");
    },

    // Henter en flat, alfabetisk sortert liste over alle publiserte moskeer
    getAlleMoskeerListe() {
        if (!this._cache || !this._cache.fylker) return [];
        const liste = [];
        for (const moskeer of Object.values(this._cache.fylker)) {
            liste.push(...moskeer);
        }
        return liste.sort((a, b) => a.navn.localeCompare(b.navn, 'no'));
    },

    // Finner en moské basert på organisasjonsnummer
    getMoskeByOrgnr(orgnr) {
        const alle = this.getAlleMoskeerListe();
        return alle.find(m => m.orgnr === orgnr) || null;
    },

    /**
     * PRIORITERINGSREGEL (Overordnet kilde = Tilganger, Reserve = Brreg):
     * Returnerer alltid bekreftede opplysninger fra Tilganger (publisert-moskeer / localStorage) først.
     * Kun dersom ingenting er registrert i Tilganger, faller den tilbake på Brreg (m.styreleder).
     */
    hentKontakt(m) {
        if (!m) {
            return {
                lederNavn: '',
                lederMobil: '',
                lederBekreftet: false,
                lederKilde: 'mangler',
                imamNavn: '',
                imamMobil: '',
                imamBekreftet: false
            };
        }

        // Slå opp eventuell overordnet oppføring fra Tilganger-registeret (publisert-cache) via orgnr
        const tilgangMoske = (m.orgnr && this._cache) ? this.getMoskeByOrgnr(m.orgnr) : null;
        const kTilgang = (tilgangMoske && tilgangMoske.kontakt) || {};
        const kLokal = m.kontakt || {};

        const tilgangLederObj = kTilgang.styreleder || {};
        const lokalLederObj = kLokal.styreleder || {};
        const tilgangImamObj = kTilgang.imam || {};
        const lokalImamObj = kLokal.imam || {};

        const tilgangLederNavn = (tilgangLederObj.navn || '').trim();
        const lokalLederNavn = (lokalLederObj.navn || '').trim();
        const tilgangLederMobil = (tilgangLederObj.mobil || '').trim();
        const lokalLederMobil = (lokalLederObj.mobil || '').trim();

        const erTilgangBekreftet = Boolean(
            tilgangLederObj.bekreftet ||
            (tilgangMoske && tilgangMoske.styrelederBekreftet) ||
            tilgangLederMobil
        );
        const erLokalBekreftet = Boolean(
            lokalLederObj.bekreftet ||
            m.styrelederBekreftet ||
            lokalLederMobil
        );

        let lederNavn = '';
        let lederKilde = 'mangler';
        const lederBekreftet = erTilgangBekreftet || erLokalBekreftet;

        if (erTilgangBekreftet && tilgangLederNavn) {
            lederNavn = tilgangLederNavn;
            lederKilde = 'tilganger';
        } else if (erLokalBekreftet && lokalLederNavn) {
            lederNavn = lokalLederNavn;
            lederKilde = 'tilganger';
        } else if (tilgangLederNavn) {
            lederNavn = tilgangLederNavn;
            lederKilde = 'tilganger';
        } else if (lokalLederNavn) {
            lederNavn = lokalLederNavn;
            lederKilde = 'tilganger';
        } else if (m.styreleder && m.styreleder.trim()) {
            lederNavn = m.styreleder.trim();
            lederKilde = 'brreg';
        }

        const lederMobil = tilgangLederMobil || lokalLederMobil || '';
        const imamNavn = (tilgangImamObj.navn || lokalImamObj.navn || '').trim();
        const imamMobil = (tilgangImamObj.mobil || lokalImamObj.mobil || '').trim();
        const imamBekreftet = Boolean(
            tilgangImamObj.bekreftet ||
            lokalImamObj.bekreftet ||
            imamNavn ||
            imamMobil
        );

        return {
            lederNavn,
            lederMobil,
            lederBekreftet,
            lederKilde,
            imamNavn,
            imamMobil,
            imamBekreftet
        };
    },

    // Lagrer oppdateringer (f.eks. fra Min Moské eller Kodegenerator) til cache og trigger synkronisering
    savePubliserte(data) {
        this._cache = data;
        try {
            localStorage.setItem('moskeene_publisert_cache', JSON.stringify(data));
        } catch (e) {
            console.error("Feil ved lagring til localStorage:", e);
        }
        this._notify();
    },

    // Sjekker om en moské har gyldig aktiv fredagsbønn (støtter array og Min Moské objekt)
    harAktivFredagsbonn(m) {
        if (!m || !m.fredagsbonn) return false;
        if (Array.isArray(m.fredagsbonn)) return m.fredagsbonn.length > 0;
        if (typeof m.fredagsbonn === 'object') {
            return Boolean(m.fredagsbonn.aktiv || m.fredagsbonn.bonnTid || (m.fredagsbonn.tider && m.fredagsbonn.tider.length > 0));
        }
        return false;
    },

    // Innboks for meldinger til administrator
    async getAdminMeldinger() {
        let meldinger = [];
        try {
            const data = await this.loadPubliserte();
            if (data && data.adminMeldinger) {
                meldinger.push(...data.adminMeldinger);
            }
        } catch (e) {}

        try {
            const lokal = localStorage.getItem('moskeene_admin_meldinger');
            if (lokal) {
                const parsed = JSON.parse(lokal);
                parsed.forEach(p => {
                    if (!meldinger.some(m => m.id === p.id)) {
                        meldinger.unshift(p);
                    }
                });
            }
        } catch (e) {}

        return meldinger;
    },

    // Sender inn ny melding til admin
    sendAdminMelding(nyMelding) {
        let alle = [];
        try {
            const eksisterende = localStorage.getItem('moskeene_admin_meldinger');
            if (eksisterende) alle = JSON.parse(eksisterende);
        } catch (e) {}

        alle.unshift(nyMelding);
        localStorage.setItem('moskeene_admin_meldinger', JSON.stringify(alle));
    },

    // Lytt på endringer på tvers av nettleserfaner (storage event)
    initStorageListener(callback) {
        window.addEventListener('storage', (e) => {
            if (e.key === 'moskeene_publisert_cache' && e.newValue) {
                try {
                    this._cache = JSON.parse(e.newValue);
                    if (callback) callback(this._cache);
                } catch (err) {}
            }
        });
    },

    subscribe(fn) {
        this._listeners.push(fn);
    },

    _notify() {
        this._listeners.forEach(fn => fn(this._cache));
    }
};

window.MoskeStore = MoskeStore;
