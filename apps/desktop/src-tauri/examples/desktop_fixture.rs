//! Test-only official mock for game_link_test.py. No fixed ports, real data or game calls.
use sc_telemetry_mock::MockServer;
use sc_telemetry_proto::v1::*;
use std::{
    io::{self, BufRead, Write},
    time::Duration,
};

fn observation(sequence: u64) -> TelemetryStreamResponse {
    TelemetryStreamResponse {
        header: Some(FrameHeader {
            sequence,
            game_time_unix_ms: 1_800_000_000_000 + 50 * sequence as i64,
        }),
        game: Some(GameFrame {
            state: 3,
            ..Default::default()
        }),
        actor: Some(ActorFrame {
            state: Some(ActorState {
                locomotion: 3,
                crew_role: 1,
                seat_name: "Pilot".into(),
                player_name: "VEGA-01".into(),
                tracked_contract: Some(ActorContract {
                    revision: 1,
                    details: Some(ContractDetails {
                        title: "医疗物资运输".into(),
                        ..Default::default()
                    }),
                }),
                uec_balance: 9_007_199_254_740_993,
                ..Default::default()
            }),
            ..Default::default()
        }),
        vehicle: Some(VehicleFrame {
            state: Some(VehicleState {
                name: "VEGA MOCK 504".into(),
                class_name: "VEGA_Test".into(),
                flight: Some(VehicleFlight {
                    state: Some(VehicleFlightState {
                        gear: Some(1),
                        ..Default::default()
                    }),
                    instruments: Some(VehicleFlightInstruments {
                        speed: 321.,
                        heading: 269.,
                        radar_altitude: 372.,
                        hydrogen_fuel: 0.72,
                        ..Default::default()
                    }),
                    ..Default::default()
                }),
                shields: Some(VehicleShields {
                    level: 0.75,
                    faces: vec![0.6, 0.9],
                }),
                ..Default::default()
            }),
        }),
        ..Default::default()
    }
}

// Synthetic allowlist only. This must never be used as a production button fallback.
fn deck_actions() -> sc_telemetry_mock::ListActions {
    let ids = [
        "v_toggle_landing_system",
        "v_lights",
        "v_light_amplification_toggle",
        "v_invoke_ping",
        "v_ifcs_vector_decoupling_toggle",
        "v_ifcs_speed_limiter_toggle",
        "v_ifcs_toggle_gforce_safety",
        "v_toggle_all_doors",
        "v_power_toggle_thrusters",
        "v_power_toggle_weapons",
        "v_power_toggle_shields",
        "v_eject",
    ];
    sc_telemetry_mock::ListActions::Ok(
        ids.into_iter()
            .map(|name| TriggerableAction {
                action_name: name.into(),
                category: if name.starts_with("v_power") {
                    "power"
                } else {
                    "flight"
                }
                .into(),
                holdable: name == "v_invoke_ping",
            })
            .collect(),
    )
}

// Each two-second segment repeats in a 22 s loop. Keep the vehicle present
// on the gunner frame so the display must check the seat, not just data presence.
fn r5(sequence: u64) -> TelemetryStreamResponse {
    let mut frame = observation(sequence);
    let actor = frame.actor.as_mut().unwrap().state.as_mut().unwrap();
    let ship = frame.vehicle.as_mut().unwrap().state.as_mut().unwrap();
    let active = |active| {
        Some(Availability {
            enabled: true,
            active,
        })
    };
    ship.flight.as_mut().unwrap().settings = Some(VehicleFlightSettings {
        ifcs_coupled: active(true),
        ifcs_speed_limiter: active(true),
        ifcs_g_safe: active(true),
        ifcs_cruise_mode: active(false),
        ..Default::default()
    });
    ship.doors = Some(VehicleDoorState {
        open_state: 2,
        lock_state: 2,
    });
    ship.power = Some(VehiclePowerState {
        powerplants: true,
        engines: true,
        weapons: true,
        coolers: true,
        life_support: true,
        gravity_generators: true,
        sensors: true,
        shield_generators: true,
        shield_emitters: true,
    });
    // Insert a targetless NAV startup between normal flight and alignment.
    let phase = match (sequence - 1) / 40 % 11 {
        0 => 0,
        1 => 10,
        n => n - 1,
    };
    frame.game.as_mut().unwrap().debug = Some(GameDebugInfo {
        fps: 60. + (sequence / 20 % 6) as f32,
        frame_time_ms: 16.,
        main_thread_ms: 7.,
        render_thread_ms: 5.,
        gpu_ms: Some(12.),
        vram: Some(VideoMemory {
            used_mb: 6144,
            budget_mb: 8192,
        }),
        server: Some(ServerPerformance {
            fps: 25.,
            min_frame_time_ms: 22.,
            max_frame_time_ms: 67.,
            hitch_count: 0,
        }),
        network: Some(NetworkStats {
            ping_ms: 28.,
            packet_loss_percent: 0.,
            bits_per_second_in: 128000,
            bits_per_second_out: 32000,
        }),
        shard_name: Some("private-test-shard".into()),
        ..Default::default()
    });
    ship.flight
        .as_mut()
        .unwrap()
        .instruments
        .as_mut()
        .unwrap()
        .quantum_fuel = Some(if phase == 4 { 0.74 } else { 0.76 });
    ship.health = Some(0.94);
    ship.annunciators = Some(VehicleAnnunciator {
        pwr: 1,
        thr: 1,
        wpn: 1,
        cool: 1,
        radr: 1,
        shld: 1,
        qdrv: 1,
        hit: 1,
        prox: 1,
        misl: if phase == 8 { 5 } else { 1 },
    });
    frame.weapons = Some(WeaponsFrame {
        preset_name: "主炮组".into(),
        weapons: vec![
            WeaponState {
                name: "脉冲炮 · 左舷".into(),
                is_powered: true,
                ready_to_fire: true,
                contained_in_preset: true,
            },
            WeaponState {
                name: "脉冲炮 · 右舷".into(),
                is_powered: true,
                ready_to_fire: false,
                contained_in_preset: false,
            },
        ],
        countermeasures: vec![
            Countermeasures {
                r#type: 1,
                // Cooldown: one stock alert while auto-follow still recommends 01.
                amount: match phase {
                    1 => 20,
                    5 => 4,
                    _ => 24,
                },
            },
            Countermeasures {
                r#type: 2,
                amount: 3,
            },
        ],
        ..Default::default()
    });
    let place = |name: &str| LocationName {
        display_name: name.into(),
        ..Default::default()
    };
    actor.location = Some(ActorLocation {
        hierarchy: vec![place("斯坦顿"), place("微科星")],
        jurisdiction: Some(place("微科集团")),
        armistice_zone: false,
    });
    let task = actor
        .tracked_contract
        .as_mut()
        .unwrap()
        .details
        .as_mut()
        .unwrap();
    task.giver_name = "新巴贝奇物流中心".into();
    task.current_objective = Some(ContractObjective {
        text: "前往星际航空港货运区".into(),
    });
    task.objectives_total = 4;
    task.objectives_completed = 2;
    task.ends_at_unix_ms = Some(1_800_002_400_000);
    let gauge = |current| Some(Gauge { current, max: 100. });
    let person = frame.actor.as_mut().unwrap();
    person.vitals = Some(ActorVitals {
        health: gauge(98.),
        oxygen: gauge(100.),
        hunger: gauge(72.),
        thirst: gauge(81.),
        body_temperature: gauge(36.8),
        heart_rate: 82. + (sequence / 20 % 4) as f32,
        gravity: 1.,
        pressure: 0.94,
        intoxication_level: 0,
    });
    person.environment = Some(ActorEnvironment {
        external_temperature: -12.,
        ambient_radiation_rate: 0.015,
        breathable_atmosphere: true,
    });
    let actor = person.state.as_mut().unwrap();
    match phase {
        10 => {
            ship.master_mode = Some(VehicleMasterModeState {
                mode: 1,
                spooled: false,
            });
            ship.quantum_travel = Some(VehicleQuantumTravel {
                state: 2,
                spool_ratio: 0.36,
                ..Default::default()
            });
        }
        1..=5 => {
            ship.quantum_travel = Some(VehicleQuantumTravel {
                state: match phase {
                    4 => 4,
                    5 => 5,
                    _ => 3,
                },
                calibration_ratio: match phase {
                    1 => 0.9967,
                    2 => f32::NAN,
                    _ => 1.,
                },
                spool_ratio: if phase == 2 { 0.36 } else { 1. },
                destination: (phase != 5).then(|| place("弧光星")),
                eta_seconds: (phase == 4).then_some(108.),
                remaining_distance_m: (phase == 4).then_some(7_142_000.),
            })
        }
        6 => {
            let flight = ship.flight.as_mut().unwrap();
            flight.state.as_mut().unwrap().gear = Some(3);
            let i = flight.instruments.as_mut().unwrap();
            i.radar_altitude = 24.;
            i.vertical_speed_indicator = -6.2;
        }
        7 => {
            actor.locomotion = 1;
            actor.crew_role = 0;
            actor.seat_name.clear();
            frame.vehicle = None;
        }
        8 => {
            actor.crew_role = 2;
            actor.seat_name = "Turret".into();
        }
        9 => {
            frame.game.as_mut().unwrap().state = 1;
            frame.actor = None;
            frame.vehicle = None;
        }
        _ => (),
    }
    frame
}

// Two seconds down, four seconds walking after treatment, then a new pilot entry.
// Deliberately no SPAWN or RESPAWN: field rescue is not a new character.
fn rescue_sequence(frames: &mut [TelemetryStreamResponse]) {
    for (i, frame) in frames.iter_mut().take(121).enumerate() {
        if i == 0 || i == 120 {
            frame.events = Some(EventsFrame {
                events: vec![GameEvent {
                    r#type: if i == 0 { 6 } else { 3 },
                }],
            });
        }
        if i < 120 {
            frame.vehicle = None;
            let actor = frame.actor.as_mut().unwrap();
            let state = actor.state.as_mut().unwrap();
            state.locomotion = 1;
            state.crew_role = 0;
            state.seat_name.clear();
            actor.vitals = Some(ActorVitals {
                health: Some(Gauge {
                    current: if i < 40 { 8.0 } else { 96.0 },
                    max: 100.0,
                }),
                oxygen: Some(Gauge {
                    current: 98.0,
                    max: 100.0,
                }),
                heart_rate: 72.0,
                ..Default::default()
            });
        }
    }
}

#[tokio::main]
async fn main() -> io::Result<()> {
    let mut lines = io::stdin().lock().lines();
    let Some(pass) = lines.next().transpose()? else {
        return Ok(());
    };
    assert!(!pass.is_empty());
    let mock = MockServer::builder()
        .passphrase(pass)
        .interval(Duration::from_millis(50))
        .frames((1..=1800).map(observation))
        .actions([("v_lights", "flight"), ("unmapped_test", "unknown")])
        .start()
        .await;
    println!("{}", mock.addr().port());
    io::stdout().flush()?;
    for line in lines {
        match line?.as_str() {
            "expire" => mock.reconfigure(|b| b.passphrase = Some(uuid::Uuid::new_v4().to_string())),
            // The mock snapshots its frame list at stream open. Configure before connecting.
            "alert" => mock.reconfigure(|b| {
                for frame in &mut b.frames {
                    if let Some(ship) = frame.vehicle.as_mut().and_then(|v| v.state.as_mut()) {
                        ship.annunciators = Some(VehicleAnnunciator {
                            misl: 5,
                            ..Default::default()
                        });
                    }
                }
            }),
            // Manual Windows tray check: five minutes of visibly changing synthetic input.
            "background" => mock.reconfigure(|b| {
                b.frames = (1..=6000)
                    .map(|n| {
                        let mut frame = observation(n);
                        let ship = frame.vehicle.as_mut().unwrap().state.as_mut().unwrap();
                        let seconds = n / 20;
                        ship.flight
                            .as_mut()
                            .unwrap()
                            .instruments
                            .as_mut()
                            .unwrap()
                            .speed = seconds as f32;
                        ship.annunciators = Some(VehicleAnnunciator {
                            misl: if seconds % 20 >= 17 { 5 } else { 1 },
                            ..Default::default()
                        });
                        frame
                    })
                    .collect();
            }),
            // R5 verification via the actual reducer, pairing and SSE projection.
            "r5" => mock.reconfigure(|b| {
                b.frames = (1..=1800).map(r5).collect();
                b.list_actions = deck_actions();
            }),
            "rescue" => mock.reconfigure(|b| rescue_sequence(&mut b.frames)),
            "counts" => {
                let c = mock.counters();
                println!(
                    "{} {} {}",
                    c.stream_opens,
                    c.list_actions_calls.len(),
                    c.trigger_calls.len()
                );
                io::stdout().flush()?;
            }
            _ => break,
        }
    }
    Ok(())
}
