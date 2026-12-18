# Table tennis tracker (web)

Browser aplikacija za analizu stonog tenisa. Sve radi na uredjaju (WebGPU/WASM), video se ne salje na server.

## Rezimi

- **Snimak**: ubaci klip, oznaci 4 ugla stola, prati lopticu, igrace i rekete, dobijes poene, brzinu udarca, mesta doskoka, 3D ponavljanje i mozes da sacuvas oznacen video.
- **Uzivo**: kamera uredjaja, pracenje loptice u realnom vremenu, opciono oznacavanje stola za procenu brzine.

## Pokretanje lokalno

```bash
./scripts/fetch-models.sh      # jednom: modeli u web/models (oko 50 MB)
cd web && python3 -m http.server 8765
# otvori http://127.0.0.1:8765
```

## Deploy

```bash
rsync -az --delete --exclude '.tmp-*' web/ nplpa-vps:/home/vaha/tt-deploy/
ssh nplpa-vps 'sudo rsync -a --delete /home/vaha/tt-deploy/ /var/www/tt/ && sudo chown -R www-data:www-data /var/www/tt && rm -rf /home/vaha/tt-deploy'
```

Zivi na https://tt.vaha.net (Caddy na nplpa-vps-u).

## Modeli i licence

- Loptica i reket: [RacketVision](https://github.com/OrcustD/RacketVision) (MIT), ONNX int8 konverzija
- Telo: MediaPipe Pose Landmarker (Apache 2.0)
- Video: Mediabunny (MPL 2.0)
- ONNX Runtime Web i MediaPipe JS se ucitavaju sa jsDelivr CDN-a
