pragma Singleton
pragma ComponentBehavior: Bound

import qs.rosa.services as Rosa
import "WeatherPlace.js" as WeatherPlace
import QtQuick
import Quickshell
import qs.services

Singleton {
    id: root

    reloadableId: "weatherState"

    property bool available: false
    property string city: ""
    property string loc: ""

    property real tempC: 0
    property real feelsLikeC: 0
    property string description: I18n.tr("")
    property int weatherCode: 0
    property int humidity: 0
    property real windSpeed: 0
    property string sunrise: ""
    property string sunset: ""

    property bool isDay: true
    property var forecast: []
    property var hourly: []

    readonly property string iconFile: root._iconFor(root.weatherCode)

    readonly property string kind: root._kindFor(root.weatherCode, root.isDay)

    function _kindFor(code, day) {
        if (code === 0 || code === 1) return day ? "sun" : "moon"
        if (code === 2) return day ? "partly" : "partlyNight"
        if (code === 45 || code === 48) return "fog"
        if (code >= 51 && code <= 67) return "rain"
        if (code >= 80 && code <= 82) return "rain"
        if ((code >= 71 && code <= 77) || code === 85 || code === 86) return "snow"
        if (code === 95 || code === 96 || code === 99) return "storm"
        return "cloud"
    }

    function _iconFor(code) {
        if (code === 0 || code === 1) return "weather/sun.svg"
        if (code === 2) return "weather/cloud-sun.svg"
        if (code === 3 || code === 45 || code === 48) return "weather/clouds.svg"
        if (code === 51 || code === 53 || code === 55 || code === 56 || code === 57) return "notch/cloud-drizzle.svg"
        if (code >= 61 && code <= 67) return "weather/cloud-rain.svg"
        if (code === 80 || code === 81 || code === 82) return "weather/cloud-rain.svg"
        if ((code >= 71 && code <= 77) || code === 85 || code === 86) return "weather/cloud-snow.svg"
        if (code === 95 || code === 96 || code === 99) return "notch/cloud-lightning.svg"
        return "weather/clouds.svg"
    }

    function _get(url, onDone) {
        var xhr = new XMLHttpRequest()
        xhr.onreadystatechange = function() {
            if (xhr.readyState === XMLHttpRequest.DONE && xhr.status === 200) {
                onDone(xhr.responseText)
            }
        }
        xhr.open("GET", url)
        xhr.send()
    }

    readonly property string configuredPlace:Rosa.Prefs.weatherPlace.trim()
    property string resolvedPlace:''
    property int requestGeneration:0
    onConfiguredPlaceChanged:{requestGeneration++;loc='';available=false;failures=0;attempt()}
    // Wall-clock schedule, so a forecast that aged during suspend refreshes on wake.
    property double nextAttempt:0
    property int failures:0
    function attempt() {
        nextAttempt=Date.now()+Math.min(300000,30000*Math.pow(2,failures))
        failures=Math.min(10,failures+1)
        reload()
    }
    function reload() {
        if(root.loc && root.resolvedPlace===root.configuredPlace){root._fetchWeather();return}
        if(!root.configuredPlace){root.available=false;return}
        const token=++root.requestGeneration,query=WeatherPlace.parse(root.configuredPlace)
        if(query.error || (!query.coordinates && !query.name)){root.available=false;return}
        if(query.coordinates){root.loc=query.coordinates;root.resolvedPlace=root.configuredPlace;root.city='';root._fetchWeather();return}
        const country=query.country ? '&countryCode='+encodeURIComponent(query.country):''
        root._get('https://geocoding-api.open-meteo.com/v1/search?name='+encodeURIComponent(query.name)+'&count=20&language=en'+country,function(text){
            if(token!==root.requestGeneration)return
            let response;try{response=JSON.parse(text)}catch(error){root.available=false;return}
            const found=WeatherPlace.pick(response.results || [],query)
            if(!found){root.available=false;return}
            root.city=found.name;root.loc=found.latitude+','+found.longitude;root.resolvedPlace=root.configuredPlace;root._fetchWeather()
        })
    }

    function _fetchWeather() {
        if (!root.loc) return
        const location=root.loc,generation=root.requestGeneration
        var parts = location.split(",")
        var lat = parts[0], lon = parts[1]
        var url = "https://api.open-meteo.com/v1/forecast?latitude=" + lat + "&longitude=" + lon
                 + "&current=temperature_2m,relative_humidity_2m,apparent_temperature,weather_code,wind_speed_10m,is_day"
                 + "&hourly=temperature_2m,weather_code,is_day"
                 + "&daily=weather_code,temperature_2m_max,temperature_2m_min,sunrise,sunset"
                 + "&timezone=auto&forecast_days=7"

        _get(url, function(text) {
            if(location!==root.loc || generation!==root.requestGeneration)return
            var json
            try { json = JSON.parse(text) } catch (e) { return }
            if (!json.current) return

            root.tempC       = json.current.temperature_2m
            root.feelsLikeC  = json.current.apparent_temperature
            root.humidity    = json.current.relative_humidity_2m
            root.windSpeed   = json.current.wind_speed_10m
            root.weatherCode = json.current.weather_code
            root.description = root._conditionFor(json.current.weather_code)
            root.isDay       = json.current.is_day !== 0

            if (json.hourly && json.hourly.time) {
                var hrs = []
                var cur = String(json.current.time || "").substring(0, 13)
                var start = 0
                for (var h = 0; h < json.hourly.time.length; h++) {
                    if (json.hourly.time[h].substring(0, 13) === cur) { start = h; break }
                }
                for (var j = start; j < json.hourly.time.length && hrs.length < 6; j++) {
                    hrs.push({
                        time:  json.hourly.time[j],
                        temp:  Math.round(json.hourly.temperature_2m[j]),
                        code:  json.hourly.weather_code[j],
                        isDay: json.hourly.is_day[j] !== 0
                    })
                }
                root.hourly = hrs
            }
            root.available   = true
            root.failures = 0
            root.nextAttempt = Date.now() + 3600000

            if (json.daily && json.daily.time) {
                var days = []
                for (var i = 0; i < json.daily.time.length; i++) {
                    days.push({
                        date:     json.daily.time[i],
                        code:     json.daily.weather_code[i],
                        tempMax:  Math.round(json.daily.temperature_2m_max[i]),
                        tempMin:  Math.round(json.daily.temperature_2m_min[i])
                    })
                }
                root.forecast = days
                if (json.daily.sunrise && json.daily.sunrise[0]) root.sunrise = json.daily.sunrise[0].split("T")[1]
                if (json.daily.sunset  && json.daily.sunset[0])  root.sunset  = json.daily.sunset[0].split("T")[1]
            }
        })
    }

    function _conditionFor(code) {
        const labels={0:'Clear sky',1:'Mostly clear',2:'Partly cloudy',3:'Overcast',45:'Fog',48:'Freezing fog',51:'Light drizzle',53:'Drizzle',55:'Heavy drizzle',56:'Freezing drizzle',57:'Freezing drizzle',61:'Light rain',63:'Rain',65:'Heavy rain',66:'Freezing rain',67:'Heavy freezing rain',71:'Light snow',73:'Snow',75:'Heavy snow',77:'Snow grains',80:'Light showers',81:'Showers',82:'Heavy showers',85:'Snow showers',86:'Heavy snow showers',95:'Thunderstorm',96:'Thunderstorm with hail',99:'Severe thunderstorm with hail'}
        return I18n.tr(labels[code] || 'Unavailable')
    }

    Timer {
        interval: 30000
        running: root.configuredPlace !== ""
        repeat: true
        triggeredOnStart: true
        // The second test covers a clock that was set back.
        onTriggered: if (Date.now() >= root.nextAttempt || root.nextAttempt - Date.now() > 3600000) root.attempt()
    }
}
