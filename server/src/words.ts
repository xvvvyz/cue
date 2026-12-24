import { get } from './db.ts';

// Everything the server itself says to them, in each language there is. What has no
// words in one of them does not compile. What Claude writes is not here (ai.ts asks it to
// write in their language), and neither is what is only said to Claude, which is in English.
//
// The app reads some of this: ` · ` parts a note, and times are as `clock` writes them.

const list = (locale: string) => (names: string[]) => new Intl.ListFormat(locale).format(names);

const en = {
  /** With no comma before the "and". */
  list: list('en-GB'),
  more: (n: number) => `${n} more`,
  duration: (h: number, m: number) => (h ? `${h}h${m ? ` ${m}m` : ''}` : `${m} min`),

  meals: { breakfast: 'Breakfast', lunch: 'Lunch', snack: 'Snack', dinner: 'Dinner', extra: 'Extra' },
  portions: (n: number) => (n === 1 ? '1 portion' : `${n} portions`),
  makes: (n: number) => `Makes ${n} portions`,
  lastCoffee: (time: string) => `Last coffee by ${time}`,
  pinch: 'a pinch',
  /** A kitchen measure of which there is more than one. */
  several: (unit: string) => (/s$/.test(unit) ? unit : `${unit}s`),

  shop: {
    title: 'Groceries',
    pickUp: (what: string) => `Pick up ${what}`,
    things: (n: number) => `${n} things`,
    items: (n: number) => (n === 1 ? '1 item' : `${n} items`),
    total: (dollars: number) => `about $${dollars}`,
  },
  freeze: {
    title: (names: string) => `Freeze the ${names}`,
    several: (n: number) => `Freeze ${n} things`,
    note: 'For later in the week',
  },

  rest: {
    stretch: 'Stretch',
    minutes: (n: number) => `About ${n} min`,
    windDown: 'Wind down',
    lightsOut: (time: string) => `Lights out at ${time}`,
    evening: (temperature: string) => ['Screens away, lights low', `Bedroom cool, around ${temperature}`, 'Phone on its charger, out of reach'],
    getUp: 'Get up',
    slept: (time: string) => `You slept ${time}.`,
    late: 'Your body clock is behind. Daylight now helps most.',
    early: 'You’ll wake early for a few days. Get evening light.',
    daylight: 'Water, then daylight',
    morning: ['A big glass of water.', 'Ten minutes outside, or by the brightest window. It sets tonight’s sleep.'],
    scale: 'Step on the scale',
    fasted: 'Before breakfast',
  },
  pack: {
    title: 'Pack',
    runner: 'Running shoes and training clothes', lifter: 'Training clothes', other: 'Clothes and chargers',
    food: 'Something with protein for the journey',
    spoils: (names: string) => `Freeze or finish what won’t keep: ${names}`,
  },

  lift: {
    about: (time: string) => `About ${time}`,
    aboutToo: (time: string) => `about ${time}`,
    raceWeek: 'Race week, lighter on purpose',
    deload: 'Deload week, lighter on purpose',
    tired: (why: string) => `${why}, so 10% lighter`,
    back: (percent: number) => `Back after a break, so ${percent}% lighter`,
    allThereIs: 'That’s all the weight you have, so on the last set do as many as you can.',
    again: 'Same weight as last time.',
    third: 'Third try. If it doesn’t go, it drops 10% next time.',
    justTheBar: 'Just the bar. Own the form.',
    plus: 'On the last set, as many as you can.',
    workout: (name: string) => `Workout ${name}`,
    squat: 'Squat', bench: 'Bench Press', row: 'Barbell Row', press: 'Overhead Press', deadlift: 'Deadlift',
    check: 'Check the weight and the reps.',
  },
  away: {
    nothing: 'No-equipment workout', dumbbells: 'Dumbbell workout',
    pick: 'Pick weights that leave two reps in the tank.',
    goblet: 'Goblet Squat', bench: 'Dumbbell Bench Press', row: 'One-Arm Dumbbell Row', plank: 'Plank',
    romanian: 'Dumbbell Romanian Deadlift', press: 'Dumbbell Shoulder Press', split: 'Dumbbell Split Squat', side: 'Side Plank',
    bulgarian: 'Bulgarian Split Squat', pushUp: 'Push-Up', bridge: 'Single-Leg Glute Bridge',
    lunge: 'Reverse Lunge', pike: 'Pike Push-Up', superman: 'Superman Hold',
  },

  run: {
    any: 'Run', easy: 'Easy run', long: 'Long run', intervals: 'Intervals', strides: 'Run with strides', atRacePace: 'Race pace run', race: 'Race',
    treadmill: 'Treadmill run', night: 'Night run', morning: 'Morning run', midday: 'Midday run', afternoon: 'Afternoon run', evening: 'Evening run',
    eased: (why: string) => `Moved from a hard run. ${why}, so keep it easy.`,
    startsAt: (time: string) => `starts at ${time}`,
    togo: (weeks: number) => (weeks === 1 ? '1 week to go' : `${weeks} weeks to go`),
    pace: (time: string, isMiles: boolean) => `${time} a ${isMiles ? 'mile' : 'kilometer'}`,
    check: 'Check the distance and the time.',
    gone: 'That run is gone.',
    unread: 'Cue couldn’t read that. Try again closer up, without glare, or type it in.',
  },
  /** The parts of a run, and what is said at the start of each. */
  step: {
    rep: (name: string, i: number, of: number) => `${name} ${i} of ${of}`,
    easy: 'Easy', long: 'Long and slow', easyCue: 'Slow enough to talk in full sentences.',
    warm: 'Warm up', warmCue: 'Easy jog. Finish with a few quick strides.',
    hard: 'Hard', hardCue: 'Hard but even. A few words at most.',
    recover: 'Recover', recoverCue: 'Jog or walk. Let your breathing settle.',
    cool: 'Cool down', coolCue: 'Bring it down gently.',
    stride: 'Stride', strideCue: 'Quick and light, not a sprint.', walkCue: 'Walk or jog.',
    racePace: 'Race pace', racePaceCue: 'Hard but steady. You could say a few words.',
    raceCue: 'Start easier than feels right. Save something for the end.',
    targetCue: (pace: string) => `${pace} gets you there. Start a touch slower.`,
  },
  race: {
    day: 'Pick the day of your race.',
    far: 'That race is more than two years away.',
    distance: 'Check the distance of your race.',
    close: 'It’s close, so training only keeps you fresh for it.',
    soon: (long: string, isMiles: boolean) => `That’s soon for the distance. Your long run reaches ${long} ${isMiles ? 'miles' : 'km'}, so start slow and walk when you need to.`,
  },

  holds: {
    couch: ['Couch stretch', 'Back shin against the wall or sofa. Squeeze that glute, ribs down.'],
    hamstring: ['Lying hamstring', 'On your back, leg straight up, hands behind the thigh.'],
    calf: ['Wall calf stretch', 'Back heel down, knee straight. Lean in.'],
    figure4: ['Figure four', 'On your back, ankle over knee. Pull the leg toward you.'],
    pigeon: ['Pigeon', 'Front shin across, hips level. Fold forward slowly.'],
    frog: ['Frog', 'Knees wide on something soft. Sit your hips back.'],
    chest: ['Doorway chest', 'Forearm on the frame, step through. Chin tucked.'],
    child: ['Child’s pose reach', 'Hips to heels, walk both hands to one side.'],
    book: ['Open book', 'On your side, knees stacked. Follow your hand with your eyes.'],
    squat: ['Deep squat', 'Heels down, elbows inside your knees. Breathe low.'],
    twist: ['Lying twist', 'Knees to one side, both shoulders heavy.'],
    legs: ['Legs up the wall', 'Let everything go. Long breaths out.'],
  } satisfies Record<string, [name: string, cue: string]>,

  ready: {
    good: 'Well recovered.',
    under: (why: string) => `A little under par: ${why}.`,
    easy: (why: string) => `Take it easy today: ${why}.`,
    rough: 'Take it easy today: it’s a rough one.',
    /** What makes a workout lighter. More follows them. */
    roughWhy: 'A rough day', lowWhy: 'You’re under-recovered',
    shortSleep: 'short sleep', lightSleep: 'light sleep', hrv: 'low HRV', heart: 'raised heart rate',
  },
  cycle: {
    lighter: 'Today’s training is lighter.',
    asPlanned: 'Train as planned. Planning workouts around your cycle doesn’t make you stronger.',
    extra: (kcal: number) => `${kcal} kcal more a day until your period, as carbs. Your body burns a little more now.`,
    heart: 'A slightly higher resting heart rate is normal now, so it takes more before Cue tells you to go easy.',
    weight: 'Your weight is judged over a whole cycle, because water moves it by a pound or so.',
    iron: 'Your meals have iron-rich food every day, to make up for what a period takes.',
    none: 'No period in over 90 days. If you don’t know why, see a doctor. Eating too little for how much you train is a common reason.',
    length: (days: number) => `Your cycles are usually ${days} days. Under 24 or over 38 is worth telling a doctor.`,
    bleeding: (days: number) => `Your periods usually last ${days} days. Over 8 is worth telling a doctor.`,
    whichDay: 'Tell me which day that was.',
  },

  trip: {
    dates: 'Say when you leave and when you’re back.',
    order: 'You can’t be back before you leave.',
    over: 'That trip is already over.',
    long: 'That’s more than a trip. Change your ZIP code instead, by telling Cue you moved.',
    somewhere: 'Away',
    newZone: 'You’re in a new time zone, so I moved your day to local time. Tell me where you’re staying and until when, and I’ll plan meals and training around it.',
  },
  move: {
    kind: 'Only workouts and runs can move to another day.',
    week: 'Training can only move to a day in the coming week.',
    race: 'A race keeps its day, and has it to itself.',
    resting: 'You’re resting that day. Tell me when you’re better, and I’ll move it.',
    liftDone: 'You already have a workout done that day.', runDone: 'You already have a run done that day.',
    unclear: 'That didn’t move. Tell me the day and the time.',
  },

  /** A medal's name, and what is under it where its number is on it. */
  medal: {
    streak: (n: string) => `${n} days on plan`, streakLabel: 'Days on plan',
    first: 'First workout', firstLabel: 'First workout', workouts: (n: string) => `${n} workouts`, workoutsLabel: 'Workouts',
    ran: (n: string, isMiles: boolean) => `${n} ${isMiles ? 'miles' : 'km'} run`, ranLabel: (isMiles: boolean) => `${isMiles ? 'Miles' : 'Km'} run`,
    lifted: (n: string, unit: string) => `${n} ${unit} lifted`, liftedLabel: (isPounds: boolean) => `${isPounds ? 'Pounds' : 'Kilos'} lifted`,
    first5k: 'First 5K', first10k: 'First 10K', half: 'First half marathon', halfLabel: 'First half', marathon: 'First marathon',
  },

  receipt: {
    bought: (n: number, total: string | null) => `${n} ${n === 1 ? 'thing is' : 'things are'} in your kitchen${total ? `, for $${total}` : ''}.`,
    extra: (names: string) => `Extra: ${names}.`,
    missing: (names: string) => `No ${names}, so I’m changing the meals that need it.`,
    rest: 'The rest is still on your list.',
    unread: 'That receipt couldn’t be read. Try again with it flat and in good light.',
  },
  file: {
    empty: (name: string) => `${name} is empty.`,
    unknown: (name: string) => `Cue can’t read ${name}. Try a CSV, PDF, Excel, Word or text file.`,
    broken: (name: string) => `${name} is damaged or too large.`,
    nothing: (name: string) => `Cue found nothing to read in ${name}. Try exporting it as CSV or PDF.`,
  },
  phone: {
    gone: 'That device is gone already.', own: 'That is the phone you are holding.',
    needsCode: 'This server asks for a code.', old: 'That code has run out. Get a new one.', tooMany: 'Too many wrong codes. Get a new one.', wrong: 'That’s not the code.',
    open: 'Open this on your iPhone', openCue: 'Open Cue',
  },
  no: {
    setUp: 'Finish setting up first.', part: 'Pick something for Cue to plan.', words: 'Say something first.', photo: 'There is no photo.',
    body: 'Check your height, weight and year of birth.',
    server: 'Something went wrong on the server.',
  },
  claude: {
    off: 'Claude isn’t connected. Set CLAUDE_CODE_OAUTH_TOKEN on the server.',
    stopped: 'Claude stopped without an answer.', slow: 'Claude took too long. Try again.', silent: 'Claude could not answer.',
    limit: (text: string) => `Claude’s limit is reached. ${text}`,
    token: 'Claude refused the sign-in token. It may have expired.',
    plan: (why: string) => `The plan did not hold together: ${why}`,
  },
};

type Words = typeof en;

/** "a las 10 PM", and "a la 1 PM". */
const at = (time: string) => `${/^1\b/.test(time) ? 'a la' : 'a las'} ${time}`;

const es: Words = {
  /** "pan y leche", but "pan e hígado". */
  list: (names) => list('es')(names).replace(/ y (?=h?[ií](?!e))/, ' e '),
  more: (n) => `${n} más`,
  duration: (h, m) => [h && `${h} h`, (m || !h) && `${m} min`].filter(Boolean).join(' '),

  meals: { breakfast: 'Desayuno', lunch: 'Almuerzo', snack: 'Merienda', dinner: 'Cena', extra: 'Extra' },
  portions: (n) => (n === 1 ? '1 porción' : `${n} porciones`),
  makes: (n) => `Rinde ${n} porciones`,
  lastCoffee: (time) => `Último café ${at(time)}`,
  pinch: 'una pizca',
  // Anything else is from before they switched, in English.
  several: (unit) => unit.replace(/ón$/, 'on').replace(/(?<=[aeiou])$/, 's').replace(/(?<=[dl]|on)$/, 'es'),

  shop: {
    title: 'Compras',
    pickUp: (what) => `Compra ${what}`,
    things: (n) => `${n} cosas`,
    items: (n) => (n === 1 ? '1 producto' : `${n} productos`),
    total: (dollars) => `unos $${dollars}`,
  },
  freeze: {
    title: (names) => `Congela ${names}`,
    several: (n) => `Congela ${n} cosas`,
    note: 'Para más adelante en la semana',
  },

  rest: {
    stretch: 'Estiramiento',
    minutes: (n) => `Unos ${n} min`,
    windDown: 'Relajación',
    lightsOut: (time) => `Apaga la luz ${at(time)}`,
    evening: (temperature) => ['Sin pantallas y con poca luz', `Cuarto fresco, a unos ${temperature}`, 'Teléfono en su cargador, fuera de tu alcance'],
    getUp: 'Levántate',
    slept: (time) => `Dormiste ${time}.`,
    late: 'Tu reloj interno va atrasado. Lo que más ayuda ahora es la luz del día.',
    early: 'Vas a despertar temprano unos días. Busca luz al atardecer.',
    daylight: 'Agua y luego luz del día',
    morning: ['Un vaso grande de agua.', 'Diez minutos afuera, o junto a la ventana con más luz. Eso prepara el sueño de esta noche.'],
    scale: 'Súbete a la báscula',
    fasted: 'Antes del desayuno',
  },
  pack: {
    title: 'Haz la maleta',
    runner: 'Zapatos para correr y ropa de entrenar', lifter: 'Ropa de entrenar', other: 'Ropa y cargadores',
    food: 'Algo con proteína para el camino',
    spoils: (names) => `Congela o termina lo que no va a durar: ${names}`,
  },

  lift: {
    about: (time) => `Aprox. ${time}`,
    aboutToo: (time) => `aprox. ${time}`,
    raceWeek: 'Semana de competencia, más ligero a propósito',
    deload: 'Semana de descarga, más ligero a propósito',
    tired: (why) => `${why}, así que 10% más ligero`,
    back: (percent) => `Vuelves de una pausa, así que ${percent}% más ligero`,
    allThereIs: 'Es todo el peso que tienes, así que en la última serie haz todas las que puedas.',
    again: 'El mismo peso que la última vez.',
    third: 'Tercer intento. Si no sale, la próxima vez baja 10%.',
    justTheBar: 'Solo la barra. Cuida la técnica.',
    plus: 'En la última serie, todas las que puedas.',
    workout: (name) => `Rutina ${name}`,
    squat: 'Sentadilla', bench: 'Press de banca', row: 'Remo con barra', press: 'Press militar', deadlift: 'Peso muerto',
    check: 'Revisa el peso y las repeticiones.',
  },
  away: {
    nothing: 'Rutina sin equipo', dumbbells: 'Rutina con mancuernas',
    pick: 'Elige pesos con los que podrías hacer dos repeticiones más.',
    goblet: 'Sentadilla goblet', bench: 'Press de banca con mancuernas', row: 'Remo a una mano', plank: 'Plancha',
    romanian: 'Peso muerto rumano con mancuernas', press: 'Press de hombros con mancuernas', split: 'Sentadilla dividida con mancuernas', side: 'Plancha lateral',
    bulgarian: 'Sentadilla búlgara', pushUp: 'Flexiones', bridge: 'Puente de glúteo a una pierna',
    lunge: 'Zancada hacia atrás', pike: 'Flexiones en pica', superman: 'Superman',
  },

  run: {
    any: 'Carrera', easy: 'Carrera suave', long: 'Carrera larga', intervals: 'Intervalos', strides: 'Carrera con aceleraciones', atRacePace: 'Carrera a ritmo de competencia', race: 'Competencia',
    treadmill: 'Carrera en caminadora', night: 'Carrera nocturna', morning: 'Carrera de la mañana', midday: 'Carrera del mediodía', afternoon: 'Carrera de la tarde', evening: 'Carrera del anochecer',
    eased: (why) => `Iba a ser una carrera fuerte. ${why}, así que ve suave.`,
    startsAt: (time) => `empieza ${at(time)}`,
    togo: (weeks) => (weeks === 1 ? 'falta 1 semana' : `faltan ${weeks} semanas`),
    pace: (time, isMiles) => `${time} por ${isMiles ? 'milla' : 'kilómetro'}`,
    check: 'Revisa la distancia y el tiempo.',
    gone: 'Esa carrera ya no está.',
    unread: 'Cue no pudo leerlo. Intenta de nuevo más cerca y sin reflejos, o escríbelo.',
  },
  step: {
    rep: (name, i, of) => `${name} ${i} de ${of}`,
    easy: 'Suave', long: 'Larga y lenta', easyCue: 'Tan despacio que puedas hablar en frases completas.',
    warm: 'Calentamiento', warmCue: 'Trote suave. Termina con unas aceleraciones cortas.',
    hard: 'Fuerte', hardCue: 'Fuerte pero parejo. Unas pocas palabras como mucho.',
    recover: 'Recuperación', recoverCue: 'Trota o camina. Deja que se calme la respiración.',
    cool: 'Enfriamiento', coolCue: 'Baja el ritmo poco a poco.',
    stride: 'Aceleración', strideCue: 'Rápido y ligero, sin ir a tope.', walkCue: 'Camina o trota.',
    racePace: 'Ritmo de competencia', racePaceCue: 'Fuerte pero constante. Podrías decir unas pocas palabras.',
    raceCue: 'Empieza más suave de lo que te pide el cuerpo. Guarda algo para el final.',
    targetCue: (pace) => `Con ${pace} lo logras. Empieza un poco más despacio.`,
  },
  race: {
    day: 'Elige el día de tu competencia.',
    far: 'Faltan más de dos años para esa competencia.',
    distance: 'Revisa la distancia de tu competencia.',
    close: 'Falta poco, así que entrenar solo te mantiene en forma para ese día.',
    soon: (long, isMiles) => `Es poco tiempo para esa distancia. Tu carrera larga llega a ${long} ${isMiles ? 'millas' : 'km'}, así que empieza despacio y camina cuando lo necesites.`,
  },

  holds: {
    couch: ['Estiramiento en el sofá', 'Espinilla de atrás contra la pared o el sofá. Aprieta ese glúteo, costillas abajo.'],
    hamstring: ['Isquiotibiales en el suelo', 'Boca arriba, pierna estirada hacia arriba, manos detrás del muslo.'],
    calf: ['Pantorrilla en la pared', 'Talón de atrás en el suelo, rodilla estirada. Inclínate hacia la pared.'],
    figure4: ['Figura cuatro', 'Boca arriba, tobillo sobre la rodilla. Acerca la pierna hacia ti.'],
    pigeon: ['Paloma', 'Espinilla de adelante cruzada, caderas niveladas. Inclínate despacio.'],
    frog: ['Rana', 'Rodillas separadas sobre algo blando. Lleva la cadera hacia atrás.'],
    chest: ['Pecho en la puerta', 'Antebrazo en el marco, da un paso adelante. Mentón adentro.'],
    child: ['Postura del niño lateral', 'Cadera a los talones, lleva las dos manos hacia un lado.'],
    book: ['Libro abierto', 'De lado, rodillas juntas. Sigue tu mano con la mirada.'],
    squat: ['Sentadilla profunda', 'Talones en el suelo, codos por dentro de las rodillas. Respira profundo.'],
    twist: ['Torsión en el suelo', 'Rodillas hacia un lado, los dos hombros en el suelo.'],
    legs: ['Piernas en la pared', 'Suelta todo. Exhala largo.'],
  },

  ready: {
    good: 'Buena recuperación.',
    under: (why) => `Un poco por debajo de lo normal: ${why}.`,
    easy: (why) => `Tómalo con calma hoy: ${why}.`,
    rough: 'Tómalo con calma hoy: es un día difícil.',
    roughWhy: 'Es un día difícil', lowWhy: 'Te falta recuperación',
    shortSleep: 'dormiste poco', lightSleep: 'dormiste algo menos', hrv: 'VFC baja', heart: 'pulso elevado',
  },
  cycle: {
    lighter: 'El entrenamiento de hoy es más ligero.',
    asPlanned: 'Entrena según el plan. Organizar el entrenamiento según tu ciclo no te hace más fuerte.',
    extra: (kcal) => `${kcal} kcal más al día hasta tu periodo, en carbohidratos. Tu cuerpo gasta un poco más ahora.`,
    heart: 'Es normal que tu pulso en reposo esté un poco más alto ahora, así que hace falta más para que Cue te pida bajar el ritmo.',
    weight: 'Tu peso se evalúa a lo largo de un ciclo completo, porque el agua lo mueve alrededor de medio kilo.',
    iron: 'Tus comidas tienen alimentos ricos en hierro todos los días, para reponer lo que se pierde con el periodo.',
    none: 'Llevas más de 90 días sin periodo. Si no sabes por qué, consulta a un médico. Comer muy poco para lo que entrenas es una causa común.',
    length: (days) => `Tus ciclos suelen durar ${days} días. Si duran menos de 24 o más de 38, conviene decírselo a un médico.`,
    bleeding: (days) => `Tus periodos suelen durar ${days} días. Si duran más de 8, conviene decírselo a un médico.`,
    whichDay: 'Dime qué día fue.',
  },

  trip: {
    dates: 'Di cuándo sales y cuándo vuelves.',
    order: 'No puedes volver antes de salir.',
    over: 'Ese viaje ya terminó.',
    long: 'Eso es más que un viaje. Mejor cambia tu código postal: dile a Cue que te mudaste.',
    somewhere: 'De viaje',
    newZone: 'Estás en otra zona horaria, así que pasé tu día a la hora local. Dime dónde te quedas y hasta cuándo, y planeo tus comidas y tu entrenamiento según eso.',
  },
  move: {
    kind: 'Solo el entrenamiento y las carreras se pueden pasar a otro día.',
    week: 'El entrenamiento solo se puede pasar a un día de la próxima semana.',
    race: 'Una competencia no cambia de día, y ese día no lleva nada más.',
    resting: 'Ese día descansas. Avísame cuando estés mejor y lo muevo.',
    liftDone: 'Ese día ya hiciste un entrenamiento.', runDone: 'Ese día ya hiciste una carrera.',
    unclear: 'No se movió. Dime el día y la hora.',
  },

  medal: {
    streak: (n) => `${n} días cumplidos`, streakLabel: 'Días cumplidos',
    first: 'Primer entrenamiento', firstLabel: 'El primero', workouts: (n) => `${n} entrenamientos`, workoutsLabel: 'Entrenamientos',
    ran: (n, isMiles) => `${n} ${isMiles ? 'millas corridas' : 'km corridos'}`, ranLabel: (isMiles) => (isMiles ? 'Millas corridas' : 'Km corridos'),
    lifted: (n, unit) => `${n} ${unit} ${unit === 'lb' ? 'levantadas' : 'levantados'}`, liftedLabel: (isPounds) => (isPounds ? 'Libras levantadas' : 'Kilos levantados'),
    first5k: 'Primeros 5K', first10k: 'Primeros 10K', half: 'Primer medio maratón', halfLabel: 'Primer medio', marathon: 'Primer maratón',
  },

  receipt: {
    bought: (n, total) => `${n === 1 ? 'Hay 1 cosa nueva' : `Hay ${n} cosas nuevas`} en tu cocina${total ? `, por $${total}` : ''}.`,
    extra: (names) => `Extra: ${names}.`,
    missing: (names) => `Faltó: ${names}. Voy a cambiar las comidas que lo necesitan.`,
    rest: 'Lo demás sigue en tu lista.',
    unread: 'No se pudo leer ese recibo. Intenta de nuevo con el recibo estirado y con buena luz.',
  },
  file: {
    empty: (name) => `${name} está vacío.`,
    unknown: (name) => `Cue no puede leer ${name}. Prueba con un archivo CSV, PDF, Excel, Word o de texto.`,
    broken: (name) => `${name} está dañado o es demasiado grande.`,
    nothing: (name) => `Cue no encontró nada que leer en ${name}. Prueba a exportarlo como CSV o PDF.`,
  },
  phone: {
    gone: 'Ese dispositivo ya no está.', own: 'Ese es el teléfono que tienes en la mano.',
    needsCode: 'Este servidor pide un código.', old: 'Ese código ya venció. Pide uno nuevo.', tooMany: 'Demasiados códigos incorrectos. Pide uno nuevo.', wrong: 'Ese no es el código.',
    open: 'Abre esto en tu iPhone', openCue: 'Abrir Cue',
  },
  no: {
    setUp: 'Primero termina la configuración.', part: 'Elige algo para que Cue lo planee.', words: 'Primero di algo.', photo: 'No hay ninguna foto.',
    body: 'Revisa tu altura, tu peso y tu año de nacimiento.',
    server: 'Algo salió mal en el servidor.',
  },
  claude: {
    off: 'Claude no está conectado. Configura CLAUDE_CODE_OAUTH_TOKEN en el servidor.',
    stopped: 'Claude se detuvo sin responder.', slow: 'Claude tardó demasiado. Intenta de nuevo.', silent: 'Claude no pudo responder.',
    limit: (text) => `Se alcanzó el límite de Claude. ${text}`,
    token: 'Claude rechazó el token de acceso. Puede que haya vencido.',
    plan: () => 'El plan no salió bien. Intenta de nuevo.',
  },
};

const ALL = { en, es };
export type Lang = keyof typeof ALL;

/** The language asked for, as in "es-MX", if it is one of these. */
export const langOf = (tag: string | null): Lang => (tag?.slice(0, 2).toLowerCase() === 'es' ? 'es' : 'en');

/** What to say, in the language of their phone. */
export const words = (lang: Lang = get('lang') ?? 'en') => ALL[lang];
