.pragma library

function normalized(value) {
    var text=String(value || '').trim().toLowerCase();
    if(typeof text.normalize==='function')return text.normalize('NFD').replace(/[\u0300-\u036f]/g,'');
    return text.replace(/[áàâãä]/g,'a').replace(/[éèêë]/g,'e').replace(/[íìîï]/g,'i').replace(/[óòôõö]/g,'o').replace(/[úùûü]/g,'u').replace(/ç/g,'c');
}
var brazilStates={ac:'Acre',al:'Alagoas',ap:'Amapá',am:'Amazonas',ba:'Bahia',ce:'Ceará',df:'Distrito Federal',es:'Espírito Santo',go:'Goiás',ma:'Maranhão',mt:'Mato Grosso',ms:'Mato Grosso do Sul',mg:'Minas Gerais',pa:'Pará',pb:'Paraíba',pr:'Paraná',pe:'Pernambuco',pi:'Piauí',rj:'Rio de Janeiro',rn:'Rio Grande do Norte',rs:'Rio Grande do Sul',ro:'Rondônia',rr:'Roraima',sc:'Santa Catarina',sp:'São Paulo',se:'Sergipe',to:'Tocantins'};
var countryNames={brazil:'BR',brasil:'BR',portugal:'PT',france:'FR',franca:'FR',germany:'DE',alemanha:'DE',spain:'ES',espanha:'ES','united states':'US','estados unidos':'US','united kingdom':'GB','reino unido':'GB',argentina:'AR',canada:'CA',
    espana:'ES',italy:'IT',italia:'IT',francia:'FR',alemania:'DE',uk:'GB',usa:'US',eeuu:'US',mexico:'MX',japan:'JP',japon:'JP',china:'CN',india:'IN',
    netherlands:'NL',holland:'NL','paises bajos':'NL',belgium:'BE',belgica:'BE',switzerland:'CH',suiza:'CH',austria:'AT',sweden:'SE',suecia:'SE',norway:'NO',noruega:'NO',
    denmark:'DK',dinamarca:'DK',finland:'FI',finlandia:'FI',ireland:'IE',irlanda:'IE',greece:'GR',grecia:'GR',poland:'PL',polonia:'PL',turkey:'TR',turquia:'TR',
    morocco:'MA',marruecos:'MA',australia:'AU',chile:'CL',colombia:'CO',peru:'PE',andorra:'AD'};
var unitedStates={al:'Alabama',ak:'Alaska',az:'Arizona',ar:'Arkansas',ca:'California',co:'Colorado',ct:'Connecticut',de:'Delaware',dc:'District of Columbia',fl:'Florida',ga:'Georgia',hi:'Hawaii',id:'Idaho',il:'Illinois',in:'Indiana',ia:'Iowa',ks:'Kansas',ky:'Kentucky',la:'Louisiana',me:'Maine',md:'Maryland',ma:'Massachusetts',mi:'Michigan',mn:'Minnesota',ms:'Mississippi',mo:'Missouri',mt:'Montana',ne:'Nebraska',nv:'Nevada',nh:'New Hampshire',nj:'New Jersey',nm:'New Mexico',ny:'New York',nc:'North Carolina',nd:'North Dakota',oh:'Ohio',ok:'Oklahoma',or:'Oregon',pa:'Pennsylvania',ri:'Rhode Island',sc:'South Carolina',sd:'South Dakota',tn:'Tennessee',tx:'Texas',ut:'Utah',vt:'Vermont',va:'Virginia',wa:'Washington',wv:'West Virginia',wi:'Wisconsin',wy:'Wyoming'};
// States of Brazil whose letters are a country's or a state's of the United States as well.
var isoToo=['al','am','ba','es','ma','mg','ms','mt','pa','pe','pr','ro','rs','sc','se','to'];
function parse(value) {
    var original=String(value || '').trim(),raw=original.split(',').map(function(x){return x.trim()});
    if(raw.length===2 && raw[0]!=='' && raw[1]!=='' && isFinite(Number(raw[0])) && isFinite(Number(raw[1]))) {
        var lat=Number(raw[0]),lon=Number(raw[1]);
        return Math.abs(lat)<=90 && Math.abs(lon)<=180 ? {coordinates:lat+','+lon,name:'',country:'',region:''}:{error:true};
    }
    var parts=raw.filter(function(x){return !!x}),country='',region='';
    if(!parts.length)return {error:true};
    for(var i=parts.length-1;i>=0;i--) {
        var known=countryNames[normalized(parts[i])];
        if(known){country=known;parts.splice(i,1);break;}
    }
    if(!country && parts.length>1 && /^[A-Za-z]{2}$/.test(parts[0])) {country=parts.shift().toUpperCase();}
    if(!country && parts.length>1 && /^[A-Za-z]{2}$/.test(parts[parts.length-1])) {
        var suffix=normalized(parts[parts.length-1]),state=unitedStates[suffix] || ''; // "Los Angeles, CA", but "Toronto, CA"
        if(brazilStates[suffix] && isoToo.indexOf(suffix)>=0){ // "Vitória, ES", but "Madrid, ES"; "Salem, SC" too
            return {name:parts[0],country:parts.pop().toUpperCase(),region:'',state:state,brazil:brazilStates[suffix]};
        }
        if(brazilStates[suffix]){country='BR';region=brazilStates[suffix];parts.pop();}
        else country=parts.pop().toUpperCase();
    }
    if(country==='BR') {
        for(var j=parts.length-1;j>=0 && parts.length>1;j--) {
            var brazilian=brazilStates[normalized(parts[j])];
            if(brazilian){region=brazilian;parts.splice(j,1);break;}
        }
    }
    if(parts.length>1 && !region)region=parts.length===2 ? parts[1]:'';
    return Object.assign({name:parts[0] || '',country:country,region:region},state ? {state:state}:{});
}
// Names come back in English, as the ones above.
function search(query) {
    var country=query.country && !query.state && !query.brazil ? '&countryCode='+encodeURIComponent(query.country):'';
    return 'https://geocoding-api.open-meteo.com/v1/search?name='+encodeURIComponent(query.name)+'&count='+(query.state || query.brazil ? 100:20)+'&language=en'+country;
}
function pick(results,query) {
    if(query.brazil) {
        var same=(results || []).filter(function(item){return normalized(item.name)===normalized(query.name)});
        var home={name:query.name,country:'BR',region:query.brazil};
        var abroad={name:query.name,country:query.country,region:'',state:query.state};
        return pick(same,home) || pick(same,abroad) || pick(results,home) || pick(results,abroad);
    }
    if(query.state) {
        // "Köln, DE" is found as Cologne: a name that differs counts last.
        var exactly=(results || []).filter(function(item){return normalized(item.name)===normalized(query.name)});
        var abroad={name:query.name,country:query.country,region:query.region};
        return pick(exactly,abroad) || pick(results,{name:query.name,country:'US',region:query.state}) || pick(results,abroad);
    }
    var matching=(results || []).filter(function(item){return !query.country || normalized(item.country_code)===normalized(query.country)});
    var exact=matching.filter(function(item){return normalized(item.name)===normalized(query.name)});
    if(exact.length)matching=exact;
    if(query.region){var regional=matching.filter(function(item){return normalized(item.admin1)===normalized(query.region) || normalized(item.admin2)===normalized(query.region) || normalized(item.country)===normalized(query.region)});if(regional.length)matching=regional;else return null;}
    matching.sort(function(a,b){return Number(b.population || 0)-Number(a.population || 0)});
    return matching[0] || null;
}
