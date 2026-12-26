// Conversions between compound units: energy, power, pressure, speed and density.
#import "../math-once.typ": calculate
#set page(width: 320pt, height: auto, margin: 12pt)

#calculate(`1 kWh to MJ`, digits: 3).display

#calculate(`1 bar to kPa`, digits: 3).display

#calculate(`1 atm to Pa`, digits: 1).display

#calculate(`100 km/h to m/s`, digits: 3).display

#calculate(`1 g/cm^3 to kg/m^3`, digits: 1).display

#calculate(`1 L to m^3`, digits: 4).display

#calculate(`1 mL to cm^3`, digits: 2).display

#calculate(`3600 J/h to W`, digits: 2).display

#calculate(`1 N*m/s to W`, digits: 2).display

#calculate(`1 kg*m/s^2 to N`, digits: 2).display

#calculate(`1 V * 1 A to W`, digits: 2).display

#calculate(`1 ohm * 2 A to V`, digits: 2).display

#calculate(`1 eV to J`, digits: 3).display

#calculate(`5 min + 30 s to h`, digits: 4).display

#calculate(`1 day to s`, digits: 0).display

#calculate(`1 mi to km`, digits: 3).display

#calculate(`1 MB to kB`, digits: 1).display

#assert(calc.abs(calculate(`1 kWh to MJ`).exact - 3.6) < 1e-12)
#assert(calc.abs(calculate(`100 km/h to m/s`).exact - 27.7777777) < 1e-6)
